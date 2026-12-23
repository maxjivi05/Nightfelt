#include "../src/rummy.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <map>
#include <set>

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

static int card(int suit, int rank, int deck = 0) { return deck * 54 + suit * 13 + rank - 2; }
static int joker(int i) { return (i / 2) * 54 + 52 + i % 2; }

static Move meld(std::vector<int> c) {
	Move m = Move::of(Mt::Meld);
	for (int x : c)
		m.add(x);
	return m;
}

static bool conserved(const RummyGame &g) {
	const auto &s = g.state();
	std::vector<int> count(size_t(g.deck_size()), 0);
	int total = 0;
	auto see = [&](int c) {
		++total;
		if (c >= 0 && c < g.deck_size())
			++count[size_t(c)];
	};
	for (int i = 0; i < s.stock_n; ++i)
		see(s.stock[i]);
	for (int i = 0; i < s.disc_n; ++i)
		see(s.disc[i]);
	for (int p = 0; p < g.players(); ++p)
		for (int i = 0; i < s.hand_n[p]; ++i)
			see(s.hand[p][i]);
	for (int i = 0; i < s.meld_n; ++i)
		for (int j = 0; j < s.melds[i].n; ++j)
			see(s.melds[i].cards[j]);
	if (total != g.deck_size())
		return false;
	for (int c : count)
		if (c != 1)
			return false;
	return true;
}

static bool counts_consistent(const RummyGame &g) {
	RummyGame h(g);
	h.refresh_counts();
	if (std::memcmp(h.state().left, g.state().left, 53) || std::memcmp(h.state().known_kind, g.state().known_kind, 53))
		return false;
	for (int p = 0; p < g.players(); ++p)
		if (std::memcmp(&h.state().known[p], &g.state().known[p], sizeof(CardSet)))
			return false;
	return true;
}

static void set_hand(RummyGame &g, int p, const std::vector<int> &want) {
	auto &s = g.state();
	std::vector<int> pool;
	const int n = int(want.size());
	auto keep = [&](int c) {
		if (std::find(want.begin(), want.end(), c) == want.end())
			pool.push_back(c);
	};
	for (int i = 0; i < s.stock_n; ++i)
		keep(s.stock[i]);
	for (int i = 0; i < s.disc_n; ++i)
		keep(s.disc[i]);
	for (int q = 0; q < g.players(); ++q)
		for (int i = 0; i < s.hand_n[q]; ++i)
			keep(s.hand[q][i]);
	size_t at = 0;
	for (int i = 0; i < n; ++i)
		s.hand[p][i] = uint8_t(want[size_t(i)]);
	s.hand_n[p] = uint8_t(n);
	for (int q = 0; q < g.players(); ++q)
		if (q != p)
			for (int i = 0; i < s.hand_n[q]; ++i)
				s.hand[q][i] = uint8_t(pool[at++]);
	for (int i = 0; i < s.disc_n; ++i)
		s.disc[i] = uint8_t(pool[at++]);
	s.stock_n = 0;
	while (at < pool.size())
		s.stock[s.stock_n++] = uint8_t(pool[at++]);
	g.refresh_counts();
}

static void test_melds() {
	RummyGame g(false, 2, {});
	g.start_match(5);
	const int p = g.turn();
	set_hand(g, p, { card(0, 14), card(0, 2), card(0, 3), card(0, 12), card(0, 13), card(1, 7), card(2, 7), card(3, 7), card(0, 7), card(1, 8) });
	CHECK(!g.is_legal(meld({ card(0, 14), card(0, 2), card(0, 3) })));
	g.apply(Move::of(Mt::DrawStock));
	CHECK(g.is_legal(meld({ card(0, 3), card(0, 14), card(0, 2) })));
	CHECK(!g.is_legal(meld({ card(0, 12), card(0, 13), card(0, 14) })));
	CHECK(!g.is_legal(meld({ card(0, 13), card(0, 14), card(0, 2) })));
	CHECK(g.is_legal(meld({ card(1, 7), card(2, 7), card(3, 7) })));
	CHECK(g.is_legal(meld({ card(1, 7), card(2, 7), card(3, 7), card(0, 7) })));
	CHECK(!g.is_legal(meld({ card(1, 7), card(2, 7) })));
	CHECK(!g.is_legal(meld({ card(1, 7), card(1, 8), card(2, 7) })));
	CHECK(!g.is_legal(meld({ card(1, 7), card(1, 7), card(1, 7) })));
	CHECK(!g.is_legal(meld({ card(1, 9), card(1, 7), card(1, 8) })) || g.state().hand[p][10] == card(1, 9));
	g.apply(meld({ card(0, 3), card(0, 14), card(0, 2) }));
	CHECK(g.state().melds[0].cards[0] == card(0, 14));
	CHECK(!g.is_legal(Move::card(Mt::LayOff, card(0, 13), 0)));
	g.apply(meld({ card(1, 7), card(2, 7), card(3, 7) }));
	CHECK(g.is_legal(Move::card(Mt::LayOff, card(0, 7), 1)));
	CHECK(!g.is_legal(Move::card(Mt::LayOff, card(1, 8), 1)));
	g.apply(Move::card(Mt::LayOff, card(0, 7), 1));
	CHECK(g.state().melds[1].n == 4);
	CHECK(conserved(g));

	RummyGame h(true, 3, {});
	h.start_match(9);
	const int q = h.turn();
	set_hand(h, q, { card(0, 14), card(0, 12), card(0, 13), card(0, 11), card(1, 7), card(2, 7), card(3, 7), card(1, 7, 1), joker(0), joker(1), card(2, 2) });
	h.apply(Move::of(Mt::DrawStock));
	while (h.state().phase == RummyGame::BuyAsk)
		h.apply(Move::of(Mt::Decline));
	CHECK(h.contract().sets == 2);
	CHECK(!h.is_legal(meld({ card(0, 14), card(0, 12), card(0, 13), card(0, 11) })));
	CHECK(h.is_legal(meld({ card(1, 7), card(2, 7), joker(0) })));
	CHECK(!h.is_legal(meld({ card(1, 7), joker(1), joker(0) })));
	CHECK(!h.is_legal(meld({ card(1, 7), card(2, 7), joker(0), joker(1) })));
	h.apply(meld({ card(1, 7), joker(0), card(2, 7) }));
	CHECK(h.state().partial);
	CHECK(!h.is_legal(Move::card(Mt::Discard, card(2, 2))));
	CHECK(!h.is_legal(Move::card(Mt::LayOff, card(3, 7), 0)));
	CHECK(h.is_legal(meld({ card(3, 7), joker(1), card(1, 7, 1) })));
	h.apply(meld({ card(3, 7), joker(1), card(1, 7, 1) }));
	CHECK(!h.state().partial);
	CHECK(h.is_legal(Move::card(Mt::Discard, card(2, 2))));
	CHECK(conserved(h));
	CHECK(counts_consistent(h));

	RummyGame k(true, 3, {});
	k.start_match(9);
	const int r = k.turn();
	k.state().hand_no = 2;
	RummyGame two(true, 3, {});
	two.start_match(3);
	while (two.contract().runs == 0) {
		Rng rng(4);
		while (!two.hand_over())
			two.apply(two.rollout_move(rng, Profile()));
		two.next_hand();
	}
	const int t = two.turn();
	set_hand(two, t, { card(0, 14), card(0, 12), card(0, 11), joker(0), card(1, 7), card(2, 7), card(3, 7), card(1, 2), card(1, 3), card(1, 4), card(1, 14) });
	two.apply(Move::of(Mt::DrawStock));
	while (two.state().phase == RummyGame::BuyAsk)
		two.apply(Move::of(Mt::Decline));
	CHECK(two.is_legal(meld({ joker(0), card(0, 14), card(0, 12), card(0, 11) })));
	CHECK(!two.is_legal(meld({ card(1, 14), card(1, 2), card(1, 3), card(1, 4) })));
	two.apply(meld({ joker(0), card(0, 14), card(0, 12), card(0, 11) }));
	CHECK(two.state().melds[0].cards[2] == joker(0));
	CHECK(two.state().melds[0].cards[3] == card(0, 14));
	(void)r;

	CHECK(joker_limit(3) == 1 && joker_limit(4) == 1 && joker_limit(5) == 2 && joker_limit(7) == 3 && joker_limit(10) == 4);
}

static RummyHand hand_of(const std::vector<std::pair<int, int>> &v, int jokers) {
	RummyHand h;
	for (auto &c : v)
		h.add(c.first, c.second - 2);
	h.jokers = jokers;
	return h;
}

static bool brute_contract(RummyHand h, Contract need, int from) {
	if (need.runs == 0 && need.sets == 0)
		return true;
	if (need.runs > 0) {
		for (int w = from; w < 4 * 13 * 14; ++w) {
			const int suit = w / (13 * 14);
			const int lo = w / 14 % 13;
			const int len = w % 14;
			if (len < need.len || lo + len > 13)
				continue;
			const unsigned win = ((1u << len) - 1) << lo;
			const int miss = len - __builtin_popcount(win & h.p1[suit]);
			if (miss > h.jokers || miss > joker_limit(len))
				continue;
			const unsigned have = win & h.p1[suit];
			for (unsigned use = have;; use = (use - 1) & have) {
				const int wild = len - __builtin_popcount(use);
				if (wild <= h.jokers && wild <= joker_limit(len)) {
					RummyHand n = h;
					n.remove(suit, use);
					n.jokers -= wild;
					if (brute_contract(n, { need.sets, need.runs - 1, need.len }, w))
						return true;
				}
				if (use == 0)
					break;
			}
		}
		return false;
	}
	for (int r = 0; r < 13; ++r)
		for (int j = 0; j <= 1; ++j) {
			if (h.jokers < j || h.rank(r) < 3 - j)
				continue;
			RummyHand n = h;
			n.jokers -= j;
			for (int k = 0; k < 3 - j; ++k)
				for (int s = 0; s < 4; ++s)
					if (n.p1[s] >> r & 1) {
						n.remove(s, 1u << r);
						break;
					}
			if (brute_contract(n, { need.sets - 1, 0, need.len }, 0))
				return true;
		}
	return false;
}

static int brute_cover(const std::vector<uint64_t> &melds, uint64_t left, const std::vector<int> &pts) {
	int best = 0;
	for (size_t i = 0; i < melds.size(); ++i)
		if ((melds[i] & left) == melds[i]) {
			int v = 0;
			for (uint64_t m = melds[i]; m; m &= m - 1)
				v += pts[size_t(__builtin_ctzll(m))];
			best = std::max(best, v + brute_cover(std::vector<uint64_t>(melds.begin() + long(i) + 1, melds.end()), left & ~melds[i], pts));
		}
	return best;
}

static void test_solvers() {
	CHECK(solve_contract(hand_of({ { 0, 7 }, { 1, 7 }, { 2, 7 }, { 0, 9 }, { 1, 9 } }, 1), { 2, 0, 0 }, nullptr, false));
	CHECK(!solve_contract(hand_of({ { 0, 7 }, { 1, 7 }, { 2, 7 }, { 0, 9 }, { 1, 10 } }, 1), { 2, 0, 0 }, nullptr, false));
	CHECK(solve_contract(hand_of({ { 0, 4 }, { 0, 6 }, { 0, 8 } }, 2), { 0, 1, 4 }, nullptr, false));
	CHECK(!solve_contract(hand_of({ { 0, 4 }, { 0, 6 } }, 2), { 0, 1, 4 }, nullptr, false));
	Rng rng(77);
	int yes = 0;
	int total = 0;
	for (int it = 0; it < 24000; ++it) {
		const Contract need = shanghai_contract(1 + it % 10);
		RummyHand h;
		int deck[108];
		for (int i = 0; i < 108; ++i)
			deck[i] = i;
		rng.shuffle(deck, 108);
		int n = 12 + int(rng.below(6));
		const int focus = int(rng.below(3));
		int got = 0;
		for (int i = 0; i < 108 && got < n; ++i) {
			const int c = deck[i] % 54;
			if (c < 52 && focus == 1 && c / 13 > 1)
				continue;
			if (c < 52 && focus == 2 && c % 13 > 4)
				continue;
			++got;
			if (c >= 52)
				++h.jokers;
			else
				h.add(c / 13, c % 13);
		}
		ContractPlan plan;
		const bool a = solve_contract(h, need, nullptr, false);
		CHECK(a == brute_contract(h, need, 0));
		CHECK(a == solve_contract(h, need, &plan, true));
		if (a)
			CHECK(plan.n == need.sets + need.runs);
		yes += a;
		++total;
	}
	std::printf("contract solver matches brute force on %d hands (%d solvable)\n", total, yes);

	std::vector<int> pts(52);
	for (int k = 0; k < 52; ++k)
		pts[size_t(k)] = std::min(k % 13 + 1, 10);
	for (int it = 0; it < 4000; ++it) {
		int deck[52];
		for (int i = 0; i < 52; ++i)
			deck[i] = i;
		rng.shuffle(deck, 52);
		uint16_t h[4] = {};
		uint64_t all = 0;
		int got = 0;
		for (int i = 0; got < 11; ++i) {
			if (it % 2 && deck[i] % 13 > 4 && i < 40)
				continue;
			h[deck[i] / 13] = uint16_t(h[deck[i] / 13] | 1u << (deck[i] % 13));
			all |= 1ull << deck[i];
			++got;
		}
		std::vector<uint64_t> melds;
		for (int r = 0; r < 13; ++r)
			for (unsigned g = 0; g < 16; ++g)
				if (__builtin_popcount(g) >= 3) {
					uint64_t m = 0;
					for (int s = 0; s < 4; ++s)
						if (g >> s & 1)
							m |= 1ull << (s * 13 + r);
					if ((m & all) == m)
						melds.push_back(m);
				}
		for (int s = 0; s < 4; ++s)
			for (int lo = 0; lo < 11; ++lo)
				for (int len = 3; len <= 5 && lo + len <= 13; ++len) {
					const uint64_t m = ((1ull << len) - 1) << (s * 13 + lo);
					if ((m & all) == m)
						melds.push_back(m);
				}
		uint16_t runs[4], sets[4];
		CHECK(best_cover(h, 0, runs, sets) == brute_cover(melds, all, pts));
	}
}

static void test_buying() {
	RummyGame g(true, 4, {});
	g.start_match(21);
	const int q = g.turn();
	CHECK(!g.is_legal(Move::of(Mt::Buy)));
	const int top = g.state().disc[0];
	g.apply(Move::of(Mt::DrawStock));
	CHECK(g.state().phase == RummyGame::BuyAsk);
	CHECK(g.turn() == (q + 1) % 4);
	CHECK(!g.is_legal(Move::of(Mt::DrawStock)));
	g.apply(Move::of(Mt::Decline));
	CHECK(g.turn() == (q + 2) % 4);
	const int b = g.turn();
	g.apply(Move::of(Mt::Buy));
	CHECK(g.state().hand_n[b] == 13);
	CHECK(g.state().known[b].has(top));
	CHECK(g.state().buys_left[b] == 2);
	CHECK(g.turn() == q && g.state().phase == RummyGame::Play && g.state().hand_n[q] == 12);
	CHECK(conserved(g));
	g.apply(Move::card(Mt::Discard, g.state().hand[q][0]));
	g.apply(Move::of(Mt::DrawStock));
	CHECK(g.turn() == (q + 2) % 4);
	g.apply(Move::of(Mt::Decline));
	CHECK(g.turn() == (q + 3) % 4);
	g.apply(Move::of(Mt::Decline));
	CHECK(g.turn() == (q + 1) % 4);
	g.apply(Move::card(Mt::Discard, g.state().hand[g.turn()][0]));
	g.state().buys_left[(q + 3) % 4] = 0;
	g.state().buys_left[q] = 0;
	g.apply(Move::of(Mt::DrawStock));
	CHECK(g.state().phase == RummyGame::Play && g.turn() == (q + 2) % 4);

	RummyGame none(true, 3, { { "buys", 0 } });
	none.start_match(3);
	none.apply(Move::of(Mt::DrawStock));
	CHECK(none.state().phase == RummyGame::Play);
	RummyGame late(true, 3, {});
	late.start_match(5);
	Rng rng(6);
	while (late.state().hand_no < 9) {
		while (!late.hand_over())
			late.apply(late.rollout_move(rng, Profile()));
		late.next_hand();
	}
	CHECK(late.state().buys_left[0] == 4);
}

static void test_taken_card() {
	RummyGame g(false, 2, {});
	g.start_match(4);
	const int p = g.turn();
	const int top = g.state().disc[0];
	g.apply(Move::of(Mt::DrawDiscard));
	CHECK(!g.is_legal(Move::card(Mt::Discard, top)));
	CHECK(g.is_legal(Move::card(Mt::Discard, g.state().hand[p][0])));
}

static void test_scoring() {
	for (int doubled = 0; doubled < 2; ++doubled) {
		RummyGame g(false, 2, { { "target", 500 } });
		g.start_match(8);
		const int p = g.turn();
		set_hand(g, p, { card(0, 2), card(0, 3), card(0, 4), card(1, 7), card(2, 7), card(3, 7), card(2, 9), card(2, 10), card(2, 11), card(3, 13) });
		if (!doubled) {
			g.apply(Move::of(Mt::DrawStock));
			g.apply(meld({ card(0, 2), card(0, 3), card(0, 4) }));
			const int drawn = g.state().hand[p][g.state().hand_n[p] - 1];
			g.apply(Move::card(Mt::Discard, drawn));
			g.apply(Move::of(Mt::DrawStock));
			const int o = g.turn();
			g.apply(Move::card(Mt::Discard, g.state().hand[o][0]));
		}
		int other = 0;
		for (int i = 0; i < g.state().hand_n[1 - p]; ++i)
			other += rummy_points(false, g.state().hand[1 - p][i]);
		g.apply(Move::of(Mt::DrawStock));
		if (doubled)
			g.apply(meld({ card(0, 2), card(0, 3), card(0, 4) }));
		g.apply(meld({ card(1, 7), card(2, 7), card(3, 7) }));
		g.apply(meld({ card(2, 9), card(2, 10), card(2, 11) }));
		const int drawn = g.state().hand[p][g.state().hand_n[p] - 1];
		if (g.is_legal(Move::card(Mt::LayOff, drawn, 0)))
			continue;
		g.apply(Move::card(Mt::Discard, drawn));
		CHECK(!g.hand_over());
		g.apply(Move::of(Mt::DrawStock));
		g.apply(Move::card(Mt::Discard, g.state().hand[1 - p][0]));
		other = 0;
		for (int i = 0; i < g.state().hand_n[1 - p]; ++i)
			other += rummy_points(false, g.state().hand[1 - p][i]);
		g.apply(Move::of(Mt::DrawDiscard));
		g.apply(Move::card(Mt::Discard, card(3, 13)));
		const int last = g.state().hand[p][0];
		CHECK(!g.hand_over() && g.state().hand_n[p] == 1);
		(void)last;
	}
	RummyGame g(false, 2, { { "target", 500 } });
	g.start_match(8);
	const int p = g.turn();
	set_hand(g, p, { card(0, 2), card(0, 3), card(0, 4), card(1, 7), card(2, 7), card(3, 7), card(2, 9), card(2, 10), card(2, 11), card(2, 12) });
	RummyGame plain(g);
	int other = 0;
	for (int i = 0; i < g.state().hand_n[1 - p]; ++i)
		other += rummy_points(false, g.state().hand[1 - p][i]);
	auto finish = [&](RummyGame &x) {
		x.apply(Move::of(Mt::DrawStock));
		const int drawn = x.state().hand[p][x.state().hand_n[p] - 1];
		if (x.state().meld_n == 0)
			x.apply(meld({ card(0, 2), card(0, 3), card(0, 4) }));
		x.apply(meld({ card(1, 7), card(2, 7), card(3, 7) }));
		x.apply(meld({ card(2, 9), card(2, 10), card(2, 11), card(2, 12) }));
		CHECK(!x.hand_over());
		x.apply(Move::card(Mt::Discard, drawn));
		CHECK(x.hand_over());
	};
	finish(g);
	CHECK(g.state().score[p] == 2 * other);
	plain.apply(Move::of(Mt::DrawStock));
	plain.apply(meld({ card(0, 2), card(0, 3), card(0, 4) }));
	plain.apply(Move::card(Mt::Discard, plain.state().hand[p][plain.state().hand_n[p] - 1]));
	plain.apply(Move::of(Mt::DrawStock));
	plain.apply(Move::card(Mt::Discard, plain.state().hand[1 - p][0]));
	other = 0;
	for (int i = 0; i < plain.state().hand_n[1 - p]; ++i)
		other += rummy_points(false, plain.state().hand[1 - p][i]);
	finish(plain);
	CHECK(plain.state().score[p] == other);

	CHECK(rummy_points(true, card(0, 2)) == 20 && rummy_points(true, card(0, 3)) == 5 && rummy_points(true, card(0, 9)) == 5);
	CHECK(rummy_points(true, card(0, 10)) == 10 && rummy_points(true, card(0, 13)) == 10 && rummy_points(true, card(0, 14)) == 15 && rummy_points(true, 52) == 25);
	CHECK(rummy_points(false, card(0, 14)) == 1 && rummy_points(false, card(0, 2)) == 2 && rummy_points(false, card(0, 10)) == 10 && rummy_points(false, card(0, 12)) == 10);
}

static void test_exhaustion() {
	for (int mode = 0; mode < 2; ++mode) {
		RummyGame g(false, 2, { { "reshuffle", mode } });
		g.start_match(31);
		std::vector<int> pile;
		int resh = 0;
		int steps = 0;
		while (!g.hand_over() && ++steps < 2000) {
			const int before = g.state().reshuffles;
			pile.assign(g.state().disc, g.state().disc + g.state().disc_n);
			g.apply(Move::of(Mt::DrawStock));
			const int p = g.turn();
			if (g.state().reshuffles != before) {
				++resh;
				const int got = g.state().hand[p][g.state().hand_n[p] - 1];
				if (mode == 0) {
					CHECK(got == pile[0]);
					CHECK(g.state().stock[g.state().stock_n - 1] == pile[1]);
				}
				CHECK(g.state().disc_n == 1 && g.state().disc[0] == pile.back());
				CHECK(int(pile.size()) == g.state().stock_n + 2);
			}
			CHECK(conserved(g));
			CHECK(counts_consistent(g));
			g.apply(Move::card(Mt::Discard, g.state().hand[p][0]));
		}
		CHECK(resh == 2);
		CHECK(g.hand_over());
	}
}

static void check_events(const std::vector<Event> &log, const RummyGame &g) {
	int starts = 0;
	int ends = 0;
	for (auto &e : log) {
		starts += e.type == Ev::HandStart;
		ends += e.type == Ev::HandEnd;
	}
	CHECK(starts == g.state().hand_no && ends == starts);
	CHECK(log.back().type == Ev::MatchEnd);
}

static Move random_legal(const RummyGame &g, Rng &rng) {
	std::vector<Move> all;
	const auto &s = g.state();
	const int p = g.turn();
	for (Mt t : { Mt::DrawStock, Mt::DrawDiscard, Mt::Buy, Mt::Decline })
		if (g.is_legal(Move::of(t)))
			all.push_back(Move::of(t));
	for (int i = 0; i < s.hand_n[p]; ++i) {
		const int c = s.hand[p][i];
		if (g.is_legal(Move::card(Mt::Discard, c)))
			all.push_back(Move::card(Mt::Discard, c));
		for (int m = 0; m < s.meld_n; ++m)
			for (int side = 0; side < 3; ++side) {
				Move v = Move::card(Mt::LayOff, c, m);
				if (side)
					v.add(side - 1);
				if (g.is_legal(v))
					all.push_back(v);
			}
	}
	std::vector<Move> cand;
	g.candidates(cand);
	for (auto &m : cand)
		if (m.type == Mt::Meld)
			all.push_back(m);
	if (s.phase == RummyGame::Play)
		for (int k = 0; k < 6; ++k) {
			Move m = Move::of(Mt::Meld, int(rng.below(2)));
			int deck[64];
			for (int i = 0; i < s.hand_n[p]; ++i)
				deck[i] = s.hand[p][i];
			rng.shuffle(deck, s.hand_n[p]);
			const int n = std::min<int>(s.hand_n[p], 3 + int(rng.below(2)));
			for (int i = 0; i < n; ++i)
				m.add(deck[i]);
			if (g.is_legal(m))
				all.push_back(m);
		}
	CHECK(!all.empty());
	return all.empty() ? Move() : all[rng.below(uint32_t(all.size()))];
}

struct Stats {
	long hands = 0, moves = 0, blocked = 0, longest = 0, reshuffles = 0, bonus = 0;
	double points = 0;
};

static void run_matches(bool sh, int np, int matches, int mode, Stats &st, uint64_t seed0) {
	std::vector<Move> cand;
	std::vector<float> logits;
	for (int k = 0; k < matches && failures < 40; ++k) {
		Options o;
		if (!sh && k % 2)
			o.push_back({ "reshuffle", 1 });
		if (sh && mode < 2 && k % 3)
			o.push_back({ "deals", 3 });
		RummyGame g(sh, np, o);
		std::vector<Event> log;
		g.log = &log;
		Rng rng(seed0 + uint64_t(k) * 7919);
		g.start_match(seed0 * 31 + uint64_t(k));
		long steps = 0;
		while (!g.match_over() && ++steps < 200000) {
			if (g.hand_over()) {
				double u[MAX_PLAYERS];
				g.utilities(u);
				double sum = 0;
				for (int p = 0; p < np; ++p)
					sum += u[p];
				CHECK(std::fabs(sum - 1) < 1e-9);
				st.reshuffles += g.state().reshuffles;
				g.next_hand();
				continue;
			}
			g.candidates(cand);
			CHECK(!cand.empty());
			for (auto &m : cand) {
				const bool ok = g.is_legal(m);
				CHECK(ok);
			}
			if (cand.empty())
				break;
			g.priors(cand, logits, Profile());
			for (float f : logits)
				CHECK(std::isfinite(f));
			Move m;
			if (mode == 0)
				m = cand[rng.below(uint32_t(cand.size()))];
			else if (mode == 1)
				m = random_legal(g, rng);
			else
				m = g.rollout_move(rng, Profile());
			const bool legal = g.is_legal(m);
			CHECK(legal);
			if (!legal)
				break;
			g.apply(m);
			CHECK(conserved(g));
			CHECK(counts_consistent(g));
			++st.moves;
			if (g.hand_over()) {
				++st.hands;
				for (int p = 0; p < np; ++p)
					st.points += g.state().hand_score[p];
				st.longest = std::max<long>(st.longest, g.state().turns);
			}
		}
		CHECK(g.match_over());
		if (g.match_over())
			check_events(log, g);
		for (auto &e : log) {
			st.blocked += e.type == Ev::HandEnd && e.b == 2;
			st.bonus += e.type == Ev::HandEnd && e.b == 1;
		}
		View v;
		g.view(v);
		CHECK(!v.winners.empty() && v.turn == -1);
		Profiles pr;
		g.learn(pr);
		for (int p = 0; p < np; ++p)
			CHECK(pr[size_t(p)].hands == 1 && pr[size_t(p)].temperature > 0);
	}
}

static void test_determinize() {
	Rng rng(99);
	long samples = 0;
	for (int k = 0; k < 160 && failures < 40; ++k) {
		const bool sh = k % 2;
		const int np = sh ? 3 + k / 2 % 3 : 2 + k / 2 % 3;
		RummyGame g(sh, np, { { "reshuffle", k / 6 % 2 } });
		g.start_match(uint64_t(k) + 500);
		std::vector<Move> cand;
		std::vector<Event> log;
		g.log = &log;
		std::map<int, std::pair<int, bool>> source;
		size_t read = 0;
		int step = 0;
		while (!g.hand_over()) {
			const bool wild = k % 5 == 0;
			g.candidates(cand);
			if (++step % 5 == 0 || g.state().reshuffles) {
				for (int obs = 0; obs < np; ++obs) {
					RummyGame d(g);
					d.log = nullptr;
					d.determinize(obs, rng);
					++samples;
					const auto &a = g.state();
					const auto &b = d.state();
					CHECK(conserved(d));
					CHECK(counts_consistent(d));
					CHECK(a.stock_n == b.stock_n && a.disc_n == b.disc_n && a.turns == b.turns);
					CHECK(!std::memcmp(a.disc, b.disc, size_t(a.disc_n)));
					CHECK(!std::memcmp(a.hand[obs], b.hand[obs], a.hand_n[obs]));
					CHECK(!std::memcmp(a.melds, b.melds, sizeof(RummyGame::Meld) * a.meld_n));
					CHECK(d.turn() == g.turn());
					CHECK(std::memcmp(&a.rng, &b.rng, sizeof(Rng)) != 0);
					for (int p = 0; p < np; ++p) {
						CHECK(a.hand_n[p] == b.hand_n[p]);
						for (auto &kv : source)
							if (kv.second.first == p) {
								bool in = false;
								for (int i = 0; i < b.hand_n[p]; ++i)
									in = in || b.hand[p][i] == kv.first;
								CHECK(in);
							}
						if (a.old_valid) {
							int old = 0;
							for (int i = 0; i < b.hand_n[p]; ++i)
								old += !b.known[p].has(b.hand[p][i]) && !b.old_cards.has(b.hand[p][i]);
							CHECK(old == b.old_hidden[p]);
							CHECK(old == a.old_hidden[p]);
						}
					}
					Profiles pr;
					CHECK(std::isfinite(d.log_likelihood(obs, pr)));
					if (samples % 7 == 0) {
						RummyGame f(g);
						f.log = nullptr;
						f.forget(obs, 0.5, rng);
						f.determinize(obs, rng);
						CHECK(conserved(f));
						CHECK(counts_consistent(f));
						Rng r2(7);
						int guard = 0;
						while (!f.hand_over() && ++guard < 20000)
							f.apply(f.rollout_move(r2, Profile()));
						CHECK(f.hand_over());
					}
				}
			}
			Move m = wild ? cand[rng.below(uint32_t(cand.size()))] : g.rollout_move(rng, Profile());
			g.apply(m);
			for (; read < log.size(); ++read) {
				const Event &e = log[read];
				if (e.type == Ev::DrawDiscard || e.type == Ev::Buy)
					source[e.cards[0]] = { e.player, true };
				if (e.type == Ev::Discard || e.type == Ev::Meld || e.type == Ev::LayOff)
					for (int c : e.cards)
						source.erase(c);
			}
		}
	}
	RummyGame g(false, 3, {});
	g.start_match(1);
	std::set<int> tops;
	for (int i = 0; i < 200; ++i) {
		RummyGame d(g);
		d.determinize(0, rng);
		tops.insert(d.state().stock[d.state().stock_n - 1]);
	}
	CHECK(tops.size() > 30);
	auto a = g.clone();
	auto b = g.clone();
	Rng ra(3), rb(3);
	while (!a->match_over()) {
		if (a->hand_over()) {
			a->next_hand();
			b->next_hand();
			continue;
		}
		const Move x = a->rollout_move(ra, Profile());
		const Move y = b->rollout_move(rb, Profile());
		CHECK(x == y);
		a->apply(x);
		b->apply(y);
	}
	CHECK(b->match_over());
	std::printf("determinize checked on %ld samples\n", samples);
}

static void test_likelihood() {
	for (int sh = 0; sh < 2; ++sh) {
		Rng rng(1234);
		double real = 0;
		int above = 0;
		int n = 0;
		for (int k = 0; k < 300; ++k) {
			RummyGame g(sh, 3, {});
			g.start_match(uint64_t(k) + 9000);
			for (int i = 0; i < 30 && !g.hand_over(); ++i)
				g.apply(g.rollout_move(rng, Profile()));
			if (g.hand_over())
				continue;
			const int me = g.turn();
			Profiles pr;
			const double truth = g.log_likelihood(me, pr);
			double mean = 0;
			for (int j = 0; j < 20; ++j) {
				RummyGame d(g);
				d.determinize(me, rng);
				const double v = d.log_likelihood(me, pr);
				mean += v / 20;
				if (truth == v)
					continue;
				above += truth > v;
				++n;
			}
			real += truth - mean;
		}
		std::printf("%s likelihood: true deal beats a random deal %.1f%% of the time\n", sh ? "shanghai" : "rummy", 100.0 * above / n);
		CHECK(above > n * 0.55);
		(void)real;
	}
}

static void strength(bool sh, int np, int matches) {
	int won = 0;
	double share = 0;
	std::vector<Move> cand;
	for (int k = 0; k < matches; ++k) {
		RummyGame g(sh, np, {});
		g.start_match(uint64_t(k) + 77);
		Rng rng(uint64_t(k) + 5);
		const int hero = k % np;
		while (!g.match_over()) {
			if (g.hand_over()) {
				g.next_hand();
				continue;
			}
			if (g.turn() == hero) {
				g.apply(g.rollout_move(rng, Profile()));
			} else {
				g.candidates(cand);
				g.apply(cand[rng.below(uint32_t(cand.size()))]);
			}
		}
		double u[MAX_PLAYERS];
		g.utilities(u);
		share += u[hero];
		won += u[hero] == 1.0;
	}
	std::printf("%s %dp: rollout policy against random candidates wins %.1f%% (even share %.1f%%)\n", sh ? "shanghai" : "rummy", np, 100 * share / matches, 100.0 / np);
	CHECK(share / matches > (np == 2 ? 0.9 : 0.8));
}

static void speed(bool sh, int np) {
	RummyGame base(sh, np, {});
	base.start_match(11);
	Rng rng(3);
	long moves = 0;
	int hands = 0;
	double cloned = 0;
	const auto t0 = std::chrono::steady_clock::now();
	RummyGame g(base);
	const int per = sh ? 200 : 4000;
	for (int d = 0; d < (sh ? 10 : 1); ++d) {
		for (int k = 0; k < per; ++k) {
			g.assign(base);
			g.determinize(0, rng);
			while (!g.hand_over()) {
				g.apply(g.rollout_move(rng, Profile()));
				++moves;
			}
			++hands;
		}
		while (!base.hand_over())
			base.apply(base.rollout_move(rng, Profile()));
		base.next_hand();
	}
	cloned = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
	std::printf("%s %dp: %.1f us per full hand rollout, %.0f moves per hand, %.3f us per move\n", sh ? "shanghai" : "rummy", np, cloned / hands, double(moves) / hands, cloned / double(moves));
}

static void test_extremes() {
	Rng rng(8);
	for (int k = 0; k < 60; ++k) {
		const bool sh = k % 3 != 0;
		RummyGame g(sh, sh ? 3 + k % 3 : 2 + k % 5, { { "buys", 6 }, { "buy_penalty", k % 4 }, { "deals", 10 }, { "rummy_bonus", k % 2 }, { "target", 150 } });
		g.start_match(uint64_t(k) + 1);
		long steps = 0;
		while (!g.match_over() && ++steps < 100000) {
			if (g.hand_over()) {
				g.next_hand();
				continue;
			}
			Move junk = Move::of(Mt(rng.below(18)), int(rng.below(256)));
			junk.n = uint8_t(rng.below(18));
			for (int i = 0; i < 16; ++i)
				junk.c[i] = uint8_t(rng.below(256));
			g.is_legal(junk);
			std::vector<Move> cand;
			g.candidates(cand);
			if (g.state().phase == RummyGame::BuyAsk)
				g.apply(Move::of(rng.below(4) ? Mt::Buy : Mt::Decline));
			else
				g.apply(k % 2 ? cand[rng.below(uint32_t(cand.size()))] : g.rollout_move(rng, Profile()));
			CHECK(conserved(g));
		}
		CHECK(g.match_over());
	}
}

int main() {
	test_extremes();
	test_melds();
	test_solvers();
	test_buying();
	test_taken_card();
	test_scoring();
	test_exhaustion();
	test_determinize();
	test_likelihood();
	auto report = [](const char *name, const Stats &s, int matches) {
		std::printf("%s: %d matches, %ld hands, %.1f moves per hand, longest %ld turns, blocked %.1f%%, bonus %.1f%%, reshuffles %.2f, points per hand %.1f\n", name, matches, s.hands, double(s.moves) / double(s.hands), s.longest, 100.0 * double(s.blocked) / double(s.hands), 100.0 * double(s.bonus) / double(s.hands), double(s.reshuffles) / double(s.hands), s.points / double(s.hands));
	};
	const char *names[] = { "random candidates", "random legal", "rollout policy" };
	for (int mode = 0; mode < 3; ++mode)
		for (int sh = 0; sh < 2; ++sh)
			for (int np = sh ? 3 : 2; np <= (sh ? 5 : 4); ++np) {
				Stats s;
				const int matches = mode == 2 ? 170 : sh ? 200 : 400;
				run_matches(sh, np, matches, mode, s, uint64_t(mode * 100 + sh * 10 + np));
				char label[80];
				std::snprintf(label, sizeof(label), "%s %dp %s", sh ? "shanghai" : "rummy", np, names[mode]);
				report(label, s, matches);
			}
	for (int np = 2; np <= 4; ++np)
		strength(false, np, 200);
	for (int np = 3; np <= 5; ++np)
		strength(true, np, 60);
	for (int np = 2; np <= 4; ++np)
		speed(false, np);
	for (int np = 3; np <= 5; ++np)
		speed(true, np);
	std::printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
	return failures ? 1 : 0;
}
