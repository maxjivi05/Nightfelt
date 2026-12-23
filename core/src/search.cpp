#include "search.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <deque>
#include <thread>

namespace nf {

namespace {

using Clock = std::chrono::steady_clock;

struct Edge {
	Move move;
	float prior = 0;
	int visits = 0;
	int seen = 0;
	double value = 0;
	int child = -1;
};

struct Node {
	std::vector<Edge> edges;
};

struct Particle {
	std::unique_ptr<Game> game;
	double log_weight = 0;
};

class Worker {
public:
	Worker(const Game &game, const Profiles &profiles, const SearchConfig &config, uint64_t seed) :
			root_game(game), profiles(profiles), config(config), rng(seed), me(game.turn()) {
		nodes.emplace_back();
	}

	void run(Clock::time_point deadline, int limit) {
		sample_deals(deadline);
		auto sim = root_game.clone();
		sim->log = nullptr;
		while (iterations < limit && !stopped()) {
			if ((iterations & 7) == 0 && iterations > 32 && Clock::now() >= deadline)
				break;
			sim->assign(*pick_deal());
			iterate(*sim);
			++iterations;
		}
	}

	const Node &root() const { return nodes.front(); }
	int iterations = 0;
	double effective = 0;

private:
	const Game &root_game;
	const Profiles &profiles;
	const SearchConfig &config;
	Rng rng;
	int me;
	std::deque<Node> nodes;
	std::vector<Particle> deals;
	std::vector<double> cumulative;
	std::vector<Move> moves;
	std::vector<float> logits;
	std::vector<std::pair<int, int>> path;
	std::vector<int> actors;
	std::vector<int> open;

	bool stopped() const { return config.stop && config.stop->load(std::memory_order_relaxed); }

	void sample_deals(Clock::time_point deadline) {
		const auto begin = Clock::now();
		const auto budget = (deadline - begin) * 2 / 5;
		double top = -1e300;
		const int want = std::max(8, config.deals / std::max(1, config.threads));
		for (int i = 0; i < want; ++i) {
			if ((i >= 8 && Clock::now() - begin > budget) || (i > 0 && stopped()))
				break;
			Particle p;
			p.game = root_game.clone();
			p.game->log = nullptr;
			if (config.forget > 0)
				p.game->forget(me, config.forget, rng);
			p.game->determinize(me, rng);
			p.log_weight = config.beliefs ? p.game->log_likelihood(me, profiles) : 0.0;
			top = std::max(top, p.log_weight);
			deals.push_back(std::move(p));
		}
		double heat = 1.0;
		for (int pass = 0; pass < 8; ++pass) {
			double sum = 0;
			double squares = 0;
			cumulative.clear();
			for (const Particle &p : deals) {
				const double w = std::exp((p.log_weight - top) / heat);
				sum += w;
				squares += w * w;
				cumulative.push_back(sum);
			}
			effective = sum * sum / std::max(squares, 1e-300);
			if (effective >= std::min<double>(6.0, double(deals.size()) * 0.25))
				break;
			heat *= 1.5;
		}
	}

	const Game *pick_deal() {
		const double r = rng.unit() * cumulative.back();
		const size_t i = size_t(std::lower_bound(cumulative.begin(), cumulative.end(), r) - cumulative.begin());
		return deals[std::min(i, deals.size() - 1)].game.get();
	}

	void iterate(Game &sim) {
		path.clear();
		actors.clear();
		int at = 0;
		int depth = 0;
		while (!sim.hand_over()) {
			const int who = sim.turn();
			sim.candidates(moves);
			if (moves.empty())
				break;
			Node &node = nodes[size_t(at)];
			open.clear();
			bool priced = false;
			for (size_t i = 0; i < moves.size(); ++i) {
				int found = -1;
				for (size_t e = 0; e < node.edges.size(); ++e)
					if (node.edges[e].move == moves[i]) {
						found = int(e);
						break;
					}
				if (found < 0) {
					if (!priced) {
						sim.priors(moves, logits, profiles[size_t(who)]);
						priced = true;
					}
					Edge e;
					e.move = moves[i];
					e.prior = logits[i];
					found = int(node.edges.size());
					node.edges.push_back(e);
				}
				open.push_back(found);
			}
			const int pick = select(node);
			for (int e : open)
				++node.edges[size_t(e)].seen;
			path.push_back({ at, pick });
			actors.push_back(who);
			Edge &edge = node.edges[size_t(pick)];
			const Move move = edge.move;
			const bool fresh = edge.visits == 0;
			int child = edge.child;
			if (!fresh && child < 0 && !(config.shallow && depth >= 0)) {
				child = edge.child = int(nodes.size());
				nodes.emplace_back();
			}
			sim.apply(move);
			++depth;
			if (fresh || child < 0 || depth > 60)
				break;
			at = child;
		}
		for (int guard = 0; guard < 4000 && !sim.hand_over(); ++guard)
			sim.apply(sim.rollout_move(rng, profiles[size_t(sim.turn())]));
		double value[MAX_PLAYERS] = {};
		sim.utilities(value);
		for (size_t i = 0; i < path.size(); ++i) {
			Edge &e = nodes[size_t(path[i].first)].edges[size_t(path[i].second)];
			++e.visits;
			e.value += value[actors[i]];
		}
	}

	int select(const Node &node) {
		float top = -1e30f;
		int visits = 0;
		double value = 0;
		for (int e : open) {
			const Edge &edge = node.edges[size_t(e)];
			top = std::max(top, edge.prior);
			visits += edge.visits;
			value += edge.value;
		}
		const double parent = visits ? value / visits : 0.5;
		double sum = 0;
		for (int e : open)
			sum += std::exp((node.edges[size_t(e)].prior - top) * 0.7);
		const double flat = 0.12 / double(open.size());
		int best = open.front();
		double score = -1e300;
		for (int e : open) {
			const Edge &edge = node.edges[size_t(e)];
			const double p = 0.88 * std::exp((edge.prior - top) * 0.7) / sum + flat;
			const double q = edge.visits ? edge.value / edge.visits : parent - 0.03;
			const double u = config.explore * p * std::sqrt(double(edge.seen) + 1.0) / (1.0 + edge.visits);
			const double v = q + u + rng.unit() * 1e-6;
			if (v > score) {
				score = v;
				best = e;
			}
		}
		return best;
	}
};

}

SearchConfig difficulty_config(int level) {
	SearchConfig c;
	switch (level) {
		case 0:
			c.threads = 1;
			c.seconds = 0.12;
			c.max_iterations = 60;
			c.deals = 8;
			c.beliefs = false;
			c.forget = 0.7;
			c.softness = 0.9;
			c.shallow = true;
			break;
		case 1:
			c.threads = 1;
			c.seconds = 0.3;
			c.max_iterations = 900;
			c.deals = 32;
			c.forget = 0.25;
			c.softness = 0.3;
			break;
		case 2:
			c.threads = 2;
			c.seconds = 0.6;
			c.max_iterations = 12000;
			c.deals = 128;
			c.softness = 0.05;
			break;
		default:
			c.threads = int(std::clamp(std::thread::hardware_concurrency() / 2, 2u, 6u));
			c.seconds = 1.2;
			c.max_iterations = 400000;
			c.deals = 512;
			break;
	}
	return c;
}

Move choose_move(const Game &game, const Profiles &profiles, const SearchConfig &config, SearchStats *stats) {
	std::vector<Move> moves;
	game.candidates(moves);
	if (moves.empty())
		return Move();
	if (moves.size() == 1 && !stats)
		return moves.front();

	const auto begin = Clock::now();
	const auto deadline = begin + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(config.seconds));
	const int threads = std::max(1, config.threads);
	std::vector<std::unique_ptr<Worker>> workers;
	Rng seeds(config.seed);
	for (int i = 0; i < threads; ++i)
		workers.push_back(std::make_unique<Worker>(game, profiles, config, seeds.next()));
	std::vector<std::thread> pool;
	const int limit = std::max(1, config.max_iterations / threads);
	for (int i = 1; i < threads; ++i)
		pool.emplace_back([&, i] { workers[size_t(i)]->run(deadline, limit); });
	workers[0]->run(deadline, limit);
	for (auto &t : pool)
		t.join();

	std::vector<SearchStats::Line> lines;
	for (const Move &m : moves)
		lines.push_back({ m, 0, 0 });
	int total = 0;
	double effective = 0;
	for (auto &w : workers) {
		total += w->iterations;
		effective += w->effective;
		for (const Edge &e : w->root().edges)
			for (auto &line : lines)
				if (line.move == e.move) {
					line.visits += e.visits;
					line.value += e.value;
				}
	}
	for (auto &line : lines)
		if (line.visits)
			line.value /= line.visits;
	std::sort(lines.begin(), lines.end(), [](const auto &a, const auto &b) { return a.visits > b.visits; });
	Move best = lines.front().move;
	if (config.softness > 0) {
		std::vector<double> weight;
		double sum = 0;
		for (auto &line : lines) {
			const double w = std::pow((line.visits + 0.01) / (lines.front().visits + 0.01), 1.0 / config.softness);
			weight.push_back(w);
			sum += w;
		}
		double r = seeds.unit() * sum;
		for (size_t i = 0; i < lines.size(); ++i) {
			r -= weight[i];
			if (r <= 0) {
				best = lines[i].move;
				break;
			}
		}
	}
	if (stats) {
		stats->iterations = total;
		stats->effective_deals = effective;
		stats->seconds = std::chrono::duration<double>(Clock::now() - begin).count();
		stats->lines = std::move(lines);
	}
	return best;
}

}
