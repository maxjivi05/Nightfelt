#include "../src/dice.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <thread>

using namespace nf;

static int failures = 0;
#define CHECK(x) \
	do { \
		if (!(x)) { \
			++failures; \
			if (failures < 40) \
				std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); \
		} \
	} while (0)

static int points(std::vector<int> faces) {
	uint8_t c[6] = {};
	for (int f : faces)
		++c[f - 1];
	return dice_keep_points(c);
}

static void test_table() {
	CHECK(points({ 1 }) == 100);
	CHECK(points({ 5 }) == 50);
	CHECK(points({ 1, 1 }) == 200);
	CHECK(points({ 5, 5 }) == 100);
	CHECK(points({ 1, 5 }) == 150);
	for (int f : { 2, 3, 4, 6 }) {
		CHECK(points({ f }) == 0);
		CHECK(points({ f, f }) == 0);
		CHECK(points({ 1, f }) == 0);
	}
	CHECK(points({ 1, 1, 1 }) == 1000);
	for (int f = 2; f <= 6; ++f)
		CHECK(points({ f, f, f }) == f * 100);
	for (int f = 1; f <= 6; ++f) {
		CHECK(points({ f, f, f, f }) == (f == 1 ? 1100 : 1000));
		CHECK(points({ f, f, f, f, f }) == 2000);
		CHECK(points({ f, f, f, f, f, f }) == 3000);
	}
	CHECK(points({ 1, 2, 3, 4, 5, 6 }) == 1500);
	CHECK(points({ 2, 2, 3, 3, 6, 6 }) == 1500);
	CHECK(points({ 2, 2, 2, 2, 6, 6 }) == 1500);
	CHECK(points({ 1, 1, 1, 1, 5, 5 }) == 1500);
	CHECK(points({ 2, 2, 2, 3, 3, 3 }) == 2500);
	CHECK(points({ 1, 1, 1, 5, 5, 5 }) == 2500);
	CHECK(points({ 4, 4, 4, 1, 5 }) == 550);
	CHECK(points({ 4, 4, 4, 1, 1, 5 }) == 650);
	CHECK(points({ 4, 4, 4, 4, 1 }) == 1100);
	CHECK(points({ 2, 3, 4, 5, 6 }) == 0);
	CHECK(points({ 2, 2, 3, 3 }) == 0);
	CHECK(points({ 2, 2, 3, 3, 4, 6 }) == 0);
	CHECK(points({}) == 0);
}

static void put(DiceGame &g, std::vector<int> faces, int phase) {
	for (int i = 0; i < 6; ++i)
		g.state().dice[i] = uint8_t(faces[size_t(i)]);
	g.state().phase = uint8_t(phase);
}

static Move keep(std::vector<int> c) {
	Move m = Move::of(Mt::Keep);
	for (int x : c)
		m.add(x);
	return m;
}

static void test_turn() {
	DiceGame g(2, {});
	g.start_match(4);
	const int p = g.turn();
	CHECK(g.is_legal(Move::of(Mt::Roll)));
	CHECK(!g.is_legal(Move::of(Mt::Bank)));
	CHECK(!g.is_legal(keep({ 0 })));
	put(g, { 1, 5, 2, 2, 2, 6 }, DiceGame::MustKeep);
	CHECK(!g.is_legal(Move::of(Mt::Roll)));
	CHECK(!g.is_legal(keep({ 5 })));
	CHECK(!g.is_legal(keep({ 0, 0 })));
	CHECK(!g.is_legal(keep({ 2, 3 })));
	CHECK(!g.is_legal(keep({ 6 })));
	CHECK(g.is_legal(keep({ 4, 2, 3 })));
	std::vector<Move> cand;
	g.candidates(cand);
	CHECK(cand.size() == 5);
	g.apply(keep({ 0 }));
	CHECK(g.state().kept_points == 100);
	CHECK(!g.is_legal(Move::of(Mt::Bank)));
	g.apply(keep({ 0, 2, 3, 4 }));
	CHECK(g.state().kept_points == 300);
	CHECK(g.state().mark[1] == 0 && g.state().mark[0] == 1);
	g.apply(Move::of(Mt::Roll));
	if (g.turn() == p) {
		CHECK(g.state().turn_points == 300);
		CHECK(g.state().mark[0] == 2 && g.state().mark[2] == 2);
		CHECK(!g.is_legal(keep({ 0 })));
	}
	DiceGame h(2, {});
	h.start_match(4);
	put(h, { 2, 2, 3, 3, 6, 6 }, DiceGame::MustKeep);
	h.apply(keep({ 0, 1, 2, 3, 4, 5 }));
	CHECK(h.is_legal(Move::of(Mt::Bank)));
	std::vector<Event> log;
	h.log = &log;
	h.apply(Move::of(Mt::Roll));
	CHECK(log[0].type == Ev::Roll && log[0].a == 6 && log[0].b == 63 && log[0].cards.size() == 6);
	DiceGame b(2, {});
	b.start_match(4);
	const int q = b.turn();
	put(b, { 1, 1, 1, 3, 4, 6 }, DiceGame::MustKeep);
	b.apply(keep({ 0, 1, 2 }));
	b.apply(Move::of(Mt::Bank));
	CHECK(b.state().score[q] == 1000 && b.turn() == 1 - q && b.state().phase == DiceGame::MustRoll);
}

static void bank_with(DiceGame &g, int value) {
	put(g, { 1, 2, 3, 4, 6, 6 }, DiceGame::MustKeep);
	std::memset(g.state().mark, 0, 6);
	g.apply(keep({ 0 }));
	g.state().kept_points = value;
	g.apply(Move::of(Mt::Bank));
}

static void bust(DiceGame &g) {
	const int p = g.state().cur;
	const int turns = g.state().turns[p];
	while (g.state().turns[p] == turns) {
		for (int i = 0; i < 5; ++i)
			g.state().mark[i] = 1;
		g.state().mark[5] = 0;
		g.state().phase = DiceGame::Choose;
		g.apply(Move::of(Mt::Roll));
	}
}

static void test_final() {
	DiceGame g(3, {});
	g.start_match(3);
	const int p = g.turn();
	const int q = (p + 1) % 3;
	const int r = (p + 2) % 3;
	std::vector<Event> log;
	g.log = &log;
	for (int i = 0; i < 3; ++i) {
		g.state().score[i] = 9000;
		g.state().opened[i] = true;
	}
	bank_with(g, 1200);
	CHECK(!g.match_over() && g.turn() == q && g.state().finisher == p);
	bank_with(g, 1200);
	CHECK(!g.match_over() && g.turn() == r);
	bust(g);
	CHECK(!g.match_over() && g.state().sudden);
	CHECK(g.turn() == p);
	bust(g);
	CHECK(g.turn() == q);
	bust(g);
	CHECK(!g.match_over() && g.turn() == p);
	bank_with(g, 500);
	CHECK(g.turn() == q && !g.match_over());
	bank_with(g, 550);
	CHECK(g.match_over() && g.turn() == -1);
	double u[MAX_PLAYERS];
	g.utilities(u);
	CHECK(u[q] == 1.0 && u[p] == 0.0);
	CHECK(log.back().type == Ev::MatchEnd && log.back().a == q);

	DiceGame a(2, {});
	a.start_match(3);
	a.state().score[a.turn()] = 9900;
	a.state().opened[a.turn()] = true;
	const int leader = a.turn();
	bank_with(a, 100);
	CHECK(a.turn() == 1 - leader && !a.match_over());
	bust(a);
	CHECK(a.match_over());
	View v;
	a.view(v);
	CHECK(v.winners.size() == 1 && v.winners[0] == leader);

	DiceGame f(2, { { "three_farkles", 1 } });
	f.start_match(3);
	const int m = f.turn();
	for (int i = 0; i < 3; ++i) {
		bust(f);
		if (i < 2)
			bust(f);
	}
	CHECK(f.state().score[m] == -1000);
}

static void test_dp() {
	DiceGame g(2, {});
	for (int open = 0; open < 2; ++open) {
		const double want = g.expected_turn(open);
		const int n = 400000;
		double sum = 0;
		Rng rng(9 + uint64_t(open));
		std::vector<Move> cand;
		std::vector<float> logits;
		DiceGame base(2, { { "opening", open ? 0 : 500 }, { "target", 10000 } });
		base.start_match(1);
		for (int i = 0; i < n; ++i) {
			DiceGame d(base);
			d.determinize(0, rng);
			const int p = d.turn();
			d.state().score[1 - p] = 0;
			while (d.turn() == p) {
				if (d.state().phase == DiceGame::Choose && d.is_legal(Move::of(Mt::Bank))) {
					const int t = d.state().turn_points + d.state().kept_points;
					int left = 0;
					for (int k = 0; k < 6; ++k)
						left += d.state().mark[k] == 0;
					if (double(t) >= d.roll_value(t, left ? left : 6)) {
						sum += t;
						break;
					}
					d.apply(Move::of(Mt::Roll));
					continue;
				}
				d.apply(d.state().phase == DiceGame::MustKeep ? d.rollout_move(rng, Profile()) : Move::of(Mt::Roll));
			}
		}
		std::printf("optimal turn value %s: table %.1f, simulation %.1f\n", open ? "after opening" : "before opening", want, sum / n);
		CHECK(std::fabs(sum / n - want) < 6);
	}
	std::printf("win chance to move at 0-0 %.3f, 5000-5000 %.3f, 9000-5000 %.3f, 5000-9000 %.3f\n", g.win_chance(0, 0), g.win_chance(5000, 5000), g.win_chance(9000, 5000), g.win_chance(5000, 9000));
	CHECK(g.win_chance(0, 0) > 0.5 && g.win_chance(0, 0) < 0.6);
	CHECK(g.win_chance(9000, 5000) > 0.9 && g.win_chance(5000, 9000) < 0.15);
}

static Move simple(const DiceGame &g, int mark) {
	const auto &s = g.state();
	std::vector<Move> cand;
	g.candidates(cand);
	if (s.phase == DiceGame::MustKeep)
		return cand[0];
	if (s.phase == DiceGame::Choose && s.turn_points + s.kept_points >= mark && g.is_legal(Move::of(Mt::Bank))) {
		const int p = g.turn();
		int top = 0;
		for (int q = 0; q < g.players(); ++q)
			if (q != p)
				top = std::max(top, s.score[q]);
		if (s.finisher < 0 || s.score[p] + s.turn_points + s.kept_points > top)
			return Move::of(Mt::Bank);
	}
	return Move::of(Mt::Roll);
}

static double duel(int np, int matches, int mark) {
	double share = 0;
	std::vector<Move> cand;
	for (int k = 0; k < matches; ++k) {
		DiceGame g(np, {});
		g.start_match(uint64_t(k) + 40);
		Rng rng(uint64_t(k) + 3);
		const int hero = k % np;
		while (!g.match_over()) {
			if (g.turn() == hero) {
				g.apply(g.rollout_move(rng, Profile()));
			} else if (mark) {
				g.apply(simple(g, mark));
			} else {
				g.candidates(cand);
				g.apply(cand[rng.below(uint32_t(cand.size()))]);
			}
		}
		double u[MAX_PLAYERS];
		g.utilities(u);
		share += u[hero];
	}
	return share / matches;
}

static void test_matches() {
	std::vector<Move> cand;
	std::vector<float> logits;
	for (int mode = 0; mode < 3; ++mode) {
		const int matches = mode == 2 ? 600 : 1000;
		long steps = 0;
		long worst = 0;
		for (int k = 0; k < matches && failures < 40; ++k) {
			const int np = 2 + k % 3;
			DiceGame g(np, { { "three_farkles", k / 3 % 2 }, { "opening", k % 5 ? 500 : 0 } });
			std::vector<Event> log;
			g.log = &log;
			g.start_match(uint64_t(k) * 13 + 1);
			Rng rng(uint64_t(k) + 0);
			long n = 0;
			while (!g.match_over() && ++n < 100000) {
				g.candidates(cand);
				CHECK(!cand.empty());
				for (auto &m : cand)
					CHECK(g.is_legal(m));
				g.priors(cand, logits, Profile());
				for (float f : logits)
					CHECK(std::isfinite(f));
				Move m;
				if (mode == 0) {
					m = cand[rng.below(uint32_t(cand.size()))];
				} else if (mode == 1) {
					do {
						const Mt types[] = { Mt::Roll, Mt::Bank, Mt::Keep, Mt::Keep, Mt::Keep };
						m = Move::of(types[rng.below(5)]);
						if (m.type == Mt::Keep)
							for (int i = 0; i < 6; ++i)
								if (rng.below(3) == 0)
									m.add(i);
					} while (!g.is_legal(m));
				} else {
					m = g.rollout_move(rng, Profile());
				}
				CHECK(g.is_legal(m));
				g.apply(m);
			}
			CHECK(g.match_over());
			steps += n;
			worst = std::max(worst, n);
			CHECK(!log.empty() && log.front().type == Ev::HandStart && log.back().type == Ev::MatchEnd);
			std::vector<int> total(size_t(np), 0);
			for (auto &e : log) {
				if (e.type == Ev::Bank)
					total[size_t(e.player)] += e.a;
				if (e.type == Ev::Bust)
					total[size_t(e.player)] -= e.b;
			}
			for (int p = 0; p < np; ++p)
				CHECK(total[size_t(p)] == g.state().score[p]);
			double u[MAX_PLAYERS];
			g.utilities(u);
			CHECK(std::count(u, u + np, 1.0) == 1);
			Profiles pr;
			g.learn(pr);
			CHECK(pr[0].hands >= 1 && pr[0].bank_at > 0);
		}
		std::printf("dice %s: %d matches, %.0f moves per match, longest %ld\n", mode == 0 ? "random candidates" : mode == 1 ? "random legal" : "rollout policy", matches, double(steps) / matches, worst);
	}
}

static void test_clone() {
	DiceGame g(2, {});
	g.start_match(77);
	auto a = g.clone();
	auto b = g.clone();
	auto c = g.clone();
	Rng r(5);
	c->determinize(0, r);
	Rng ra(1), rb(1), rc(1);
	bool differs = false;
	while (!a->match_over()) {
		const Move x = a->rollout_move(ra, Profile());
		const Move y = b->rollout_move(rb, Profile());
		CHECK(x == y);
		a->apply(x);
		b->apply(y);
		if (!c->match_over()) {
			const Move z = c->rollout_move(rc, Profile());
			differs = differs || z != x;
			c->apply(z);
		}
	}
	CHECK(b->match_over() && differs);
}

int main() {
	const auto t0 = std::chrono::steady_clock::now();
	std::vector<std::thread> pool;
	for (int i = 0; i < 4; ++i)
		pool.emplace_back([] { DiceGame g(2, {}); });
	for (auto &t : pool)
		t.join();
	std::printf("tables built in %.0f ms\n", std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count());
	test_table();
	test_turn();
	test_final();
	test_dp();
	test_matches();
	test_clone();
	for (int np = 2; np <= 4; ++np) {
		const double v = duel(np, 1000, 0);
		std::printf("dice %dp: rollout policy against random candidates wins %.1f%%\n", np, 100 * v);
		CHECK(v > 0.9);
	}
	for (int mark : { 300, 350, 400, 500, 700 }) {
		const double v = duel(2, 20000, mark);
		std::printf("dice 2p: rollout policy against bank at %d wins %.1f%%\n", mark, 100 * v);
		CHECK(v > 0.5);
	}
	Rng rng(2);
	DiceGame base(2, {});
	base.start_match(6);
	DiceGame g(base);
	long moves = 0;
	const int n = 20000;
	const auto t1 = std::chrono::steady_clock::now();
	for (int k = 0; k < n; ++k) {
		g.assign(base);
		g.determinize(0, rng);
		while (!g.match_over()) {
			g.apply(g.rollout_move(rng, Profile()));
			++moves;
		}
	}
	const double us = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t1).count();
	std::printf("dice: %.1f us per full match rollout, %.0f moves, %.3f us per move\n", us / n, double(moves) / n, us / double(moves));
	std::printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
	return failures ? 1 : 0;
}
