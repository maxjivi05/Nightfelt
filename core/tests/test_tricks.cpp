#include "../src/search.h"
#include "../src/trick_game.h"

#include <chrono>
#include <cstdio>
#include <set>
#include <thread>

using namespace nf;

static int failures = 0;
#define CHECK(x) \
	do { \
		if (!(x)) { \
			if (++failures < 30) \
				std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); \
		} \
	} while (0)

static int bits(uint64_t v) { return __builtin_popcountll(v); }

static uint64_t all_cards(const TrickState &s) {
	uint64_t m = s.hole | s.played;
	int n = bits(s.hole) + bits(s.played);
	for (uint64_t h : s.hand) {
		m |= h;
		n += bits(h);
	}
	CHECK(n == bits(m));
	return m;
}

static const char *name(Kind k) {
	static const char *n[] = { "blackbird", "spades", "hearts", "euchre" };
	return n[int(k)];
}

static void play_matches(Kind kind, const Options &options, int matches, bool random) {
	Rng rng(77);
	Profile who;
	int hands = 0;
	int longest = 0;
	for (int i = 0; i < matches; ++i) {
		TrickGame g(kind, options);
		g.start_match(uint64_t(i) + 1);
		const uint64_t deck = all_cards(g.state());
		int count = 0;
		std::vector<Move> moves;
		std::vector<float> logits;
		while (!g.match_over() && count < 400) {
			while (!g.hand_over()) {
				g.candidates(moves);
				CHECK(!moves.empty());
				if (moves.empty())
					return;
				for (const Move &m : moves)
					CHECK(g.is_legal(m));
				g.priors(moves, logits, who);
				for (float v : logits)
					CHECK(std::isfinite(v));
				const Move roll = g.rollout_move(rng, who);
				CHECK(g.is_legal(roll));
				if (rng.below(20) == 0) {
					const int o = int(rng.below(4));
					TrickGame d(g);
					d.determinize(o, rng);
					CHECK(all_cards(d.state()) == deck);
					CHECK(d.state().hand[o] == g.state().hand[o]);
					for (int p = 0; p < 4; ++p) {
						CHECK(bits(d.state().hand[p]) == bits(g.state().hand[p]));
						if (p != o && g.state().trump >= 0)
							for (int c = 0; c < 57; ++c)
								if (d.state().hand[p] >> c & 1) {
									const int suit = kind == Kind::Blackbird ? (c == 56 ? g.state().trump : c / 14) : c / 13;
									if (kind != Kind::Euchre)
										CHECK(!(g.state().voids[p] >> suit & 1));
								}
					}
					Profiles pr;
					CHECK(std::isfinite(d.log_likelihood(o, pr)));
				}
				g.apply(random ? moves[rng.below(uint32_t(moves.size()))] : roll);
				CHECK(all_cards(g.state()) == deck);
			}
			++count;
			++hands;
			const TrickState &s = g.state();
			if (kind == Kind::Hearts) {
				const int sum = s.points[0] + s.points[1] + s.points[2] + s.points[3];
				CHECK(sum == 26);
			}
			if (kind == Kind::Blackbird)
				CHECK(s.points[0] + s.points[1] + s.points[2] + s.points[3] == (option(options, "ruleset", 0) ? 180 : 120));
			if (kind == Kind::Spades)
				CHECK(s.tricks[0] + s.tricks[1] + s.tricks[2] + s.tricks[3] == 13);
			double u[MAX_PLAYERS];
			g.utilities(u);
			for (int p = 0; p < 4; ++p)
				CHECK(u[p] >= 0 && u[p] <= 1);
			g.next_hand();
		}
		CHECK(random || g.match_over());
		longest = std::max(longest, count);
	}
	std::printf("%-10s %s matches=%d avg_hands=%.1f longest=%d\n", name(kind), random ? "random " : "policy ", matches, double(hands) / matches, longest);
}

static double duel(Kind kind, const SearchConfig &a, const SearchConfig &b, int matches) {
	std::vector<double> wins(16, 0);
	std::vector<std::thread> pool;
	for (int w = 0; w < 8; ++w)
		pool.emplace_back([&, w] {
			for (int i = w; i < matches; i += 8) {
				TrickGame g(kind, {});
				g.start_match(uint64_t(i / 2) * 7919 + 13);
				Profiles pr;
				uint64_t step = uint64_t(i) << 32;
				int hands = 0;
				while (!g.match_over() && hands < 60) {
					while (!g.hand_over()) {
						const int p = g.turn();
						const bool first = kind == Kind::Hearts ? (p % 2) == (i & 1) : (p & 1) == (i & 1);
						SearchConfig c = first ? a : b;
						c.threads = 1;
						c.seconds = 30;
						c.seed = ++step;
						g.apply(choose_move(g, pr, c));
					}
					g.learn(pr);
					++hands;
					g.next_hand();
				}
				double u[MAX_PLAYERS];
				g.utilities(u);
				const double mine = u[i & 1] + u[(i & 1) + 2];
				const double theirs = u[(i & 1) ^ 1] + u[((i & 1) ^ 1) + 2];
				wins[size_t(w)] += mine > theirs ? 1.0 : mine == theirs ? 0.5 : 0.0;
			}
		});
	for (auto &t : pool)
		t.join();
	double s = 0;
	for (double v : wins)
		s += v;
	return s / matches;
}

static void rule_checks() {
	{
		TrickGame g(Kind::Spades, {});
		g.start_match(5);
		CHECK(!g.is_legal(Move::of(Mt::BlindNil)));
		for (int i = 0; i < 4; ++i)
			g.apply(Move::of(Mt::Bid, 3));
		CHECK(g.turn() == ((g.state().dealer + 1) & 3));
		const uint64_t h = g.state().hand[g.turn()];
		if (h & ~(uint64_t(0x1FFF) << 39))
			CHECK(!(g.legal_plays() & (uint64_t(0x1FFF) << 39)));
	}
	{
		TrickGame g(Kind::Hearts, { { "target", 100 } });
		g.start_match(9);
		Rng rng(3);
		for (int i = 0; i < 4; ++i)
			g.apply(g.rollout_move(rng, Profile()));
		CHECK(g.legal_plays() == 1);
	}
	for (int seed = 1; seed < 400; ++seed) {
		TrickGame g(Kind::Blackbird, {});
		g.start_match(uint64_t(seed));
		CHECK(!g.is_legal(Move::of(Mt::Bid, 13)));
		CHECK(g.is_legal(Move::of(Mt::Bid, 14)));
		for (int i = 0; i < 3; ++i)
			g.apply(Move::of(Mt::Pass));
		CHECK(!g.is_legal(Move::of(Mt::Pass)));
		g.apply(Move::of(Mt::Bid, 14));
		CHECK(bits(g.state().hand[g.state().bidder]) == 14);
		Rng rng{ uint64_t(seed) };
		g.apply(g.rollout_move(rng, Profile()));
		g.apply(g.rollout_move(rng, Profile()));
		CHECK(g.turn() == ((g.state().dealer + 1) & 3));
		while (!g.hand_over()) {
			const int p = g.turn();
			const TrickState &s = g.state();
			if (s.trick_count && (s.hand[p] >> 56 & 1))
				CHECK(g.legal_plays() >> 56 & 1);
			g.apply(g.rollout_move(rng, Profile()));
		}
		const TrickState &s = g.state();
		const int team = s.bidder & 1;
		const int got = s.points[team] + s.points[team + 2];
		CHECK(s.scores[team] == (got >= 70 ? got : -70));
	}
}

int main(int argc, char **argv) {
	const bool strength = argc > 1;
	rule_checks();
	for (Kind k : { Kind::Blackbird, Kind::Spades, Kind::Hearts, Kind::Euchre }) {
		play_matches(k, {}, 200, true);
		play_matches(k, {}, 300, false);
	}
	play_matches(Kind::Blackbird, { { "ruleset", 1 } }, 200, false);
	play_matches(Kind::Blackbird, { { "ruleset", 2 } }, 200, false);
	play_matches(Kind::Euchre, { { "stick_dealer", 0 } }, 200, false);

	for (Kind k : { Kind::Blackbird, Kind::Spades, Kind::Hearts, Kind::Euchre }) {
		TrickGame g(k, {});
		g.start_match(4);
		SearchConfig c;
		c.threads = 1;
		c.seconds = 1;
		c.max_iterations = 1 << 30;
		SearchStats st;
		choose_move(g, Profiles(), c, &st);
		std::printf("%-10s search from the deal: %d full-hand simulations/s per thread, %zu options\n", name(k), int(st.iterations / st.seconds), st.lines.size());
	}
	if (strength) {
		const int n = std::atoi(argv[1]);
		for (Kind k : { Kind::Blackbird, Kind::Spades, Kind::Hearts, Kind::Euchre }) {
			SearchConfig easy = difficulty_config(0);
			SearchConfig mid = difficulty_config(1);
			SearchConfig full = difficulty_config(2);
			full.max_iterations = 4000;
			SearchConfig blind = full;
			blind.beliefs = false;
			blind.forget = 1.0;
			std::printf("%-10s expert beats casual %.3f  expert beats easy %.3f  with memory beats without %.3f\n", name(k),
					duel(k, full, mid, n), duel(k, full, easy, n), duel(k, full, blind, n));
			std::fflush(stdout);
		}
	}
	std::printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
	return failures ? 1 : 0;
}
