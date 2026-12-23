#include "search.h"
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <thread>

using namespace nf;

struct Side {
	bool policy = false;
	SearchConfig search;
};

static double duel(const std::string &kind, int seats, const Options &options, const Side &a, const Side &b, int matches, long *stuck) {
	std::vector<double> share(12, 0);
	std::vector<std::thread> pool;
	std::atomic<long> cut{ 0 };
	for (int w = 0; w < 12; ++w)
		pool.emplace_back([&, w] {
			for (int i = w; i < matches; i += 12) {
				auto g = make_game(kind, seats, options);
				g->start_match(uint64_t(i / seats) * 7919 + 13);
				const int hero = i % seats;
				Profiles pr;
				Rng rng(uint64_t(i) + 99);
				uint64_t step = uint64_t(i) << 32;
				long moves = 0;
				while (true) {
					while (!g->hand_over() && moves < 20000) {
						const int p = g->turn();
						const Side &s = p == hero ? a : b;
						if (s.policy) {
							g->apply(g->rollout_move(rng, pr[size_t(p)]));
						} else {
							SearchConfig c = s.search;
							c.threads = 1;
							c.seconds = 30;
							c.seed = ++step;
							g->apply(choose_move(*g, pr, c));
						}
						++moves;
					}
					if (moves >= 20000) {
						++cut;
						break;
					}
					g->learn(pr);
					if (g->match_over())
						break;
					g->next_hand();
				}
				View v;
				g->view(v);
				for (int winner : v.winners)
					if (winner == hero)
						share[size_t(w)] += 1.0 / double(v.winners.size());
			}
		});
	for (auto &t : pool)
		t.join();
	double s = 0;
	for (double v : share)
		s += v;
	*stuck += cut;
	return s / matches;
}

int main(int argc, char **argv) {
	const int n = argc > 1 ? std::atoi(argv[1]) : 120;
	const int budget = argc > 2 ? std::atoi(argv[2]) : 1500;
	struct Setup {
		const char *kind;
		int seats;
		Options options;
	};
	const Setup setups[] = { { "rummy", 2, { { "target", 100 } } }, { "shanghai", 3, { { "deals", 3 } } }, { "ten_thousand", 2, {} } };
	Side easy, casual, expert, policy;
	policy.policy = true;
	easy.search = difficulty_config(0);
	casual.search = difficulty_config(1);
	expert.search = difficulty_config(2);
	expert.search.max_iterations = budget;
	for (const Setup &s : setups) {
		if (argc > 3 && std::string(argv[3]) != s.kind)
			continue;
		long stuck = 0;
		const double even = 1.0 / s.seats;
		const double noise = std::sqrt(even * (1 - even) / n);
		const double x = duel(s.kind, s.seats, s.options, expert, easy, n, &stuck);
		const double y = duel(s.kind, s.seats, s.options, expert, casual, n, &stuck);
		const double z = duel(s.kind, s.seats, s.options, expert, policy, n, &stuck);
		std::printf("%-13s seats=%d even=%.3f noise=%.3f  expert vs easy %.3f  vs casual %.3f  vs plain policy %.3f  stuck=%ld\n", s.kind, s.seats, even, noise, x, y, z, stuck);
		std::fflush(stdout);
	}
}
