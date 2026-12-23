#include "dice.h"
#include "rummy.h"
#include "trick_game.h"

#include <algorithm>

namespace nf {

namespace {

constexpr int BIRD = 56;
constexpr int SCORE_LIMIT = 10000000;
constexpr int HAND_LIMIT = 1000000;

constexpr uint64_t bit(int c) { return uint64_t(1) << c; }
inline int count(uint64_t m) { return __builtin_popcountll(m); }

template <class T>
bool within(T v, int low, int high) {
	return int(v) >= low && int(v) <= high;
}

template <class T>
bool within(const T *v, int n, int low, int high) {
	return std::all_of(v, v + n, [&](T x) { return within(x, low, high); });
}

template <class T, size_t N>
bool same(const T (&a)[N], const T (&b)[N]) {
	return std::equal(a, a + N, b);
}

template <class T, size_t N>
bool blank(const T (&a)[N], T value = T()) {
	return std::all_of(a, a + N, [&](T x) { return x == value; });
}

bool seeded(const Rng &r) { return r.s[0] || r.s[1]; }

}

bool TrickGame::valid(const TrickState &n) const {
	if (n.kind != s.kind || n.phase > Phase::Done || !seeded(n.rng))
		return false;
	const bool blackbird = n.kind == Kind::Blackbird;
	const bool spades = n.kind == Kind::Spades;
	const bool hearts = n.kind == Kind::Hearts;
	const bool euchre = n.kind == Kind::Euchre;
	const int kitty = blackbird ? rules.nest : euchre ? 4 : 0;
	const int size = (count(t->deck) - kitty) / 4;
	const bool playing = n.phase == Phase::Play || n.phase == Phase::Done;
	if (n.hand_size != size || !within(n.hand_no, 1, HAND_LIMIT) || (n.match_done && n.phase != Phase::Done))
		return false;
	if (!within(n.turn, 0, 3) || !within(n.dealer, 0, 3) || !within(n.leader, 0, 3) || !within(n.first_leader, 0, 3) || !within(n.bidder, -1, 3) || !within(n.alone, -1, 3))
		return false;
	if (!within(n.scores, 4, -SCORE_LIMIT, SCORE_LIMIT) || !within(n.hand_scores, 4, -10000, 10000) || !within(n.bags, 4, 0, spades ? 9 : 0) || !within(n.pass_level, 4, 0, 255))
		return false;
	if (!hearts && (n.scores[0] != n.scores[2] || n.scores[1] != n.scores[3] || n.bags[0] != n.bags[2] || n.bags[1] != n.bags[3]))
		return false;
	if (n.bidder < 0 && n.alone >= 0)
		return false;

	uint64_t held = n.hole;
	int total = count(n.hole) + count(n.played);
	for (uint64_t h : n.hand) {
		held |= h;
		total += count(h);
	}
	if ((held | n.played) != t->deck || total != count(t->deck))
		return false;

	const int seat = (n.turn - n.dealer - 1) & 3;
	int extra = -1;
	int hole = kitty;
	switch (n.phase) {
		case Phase::Bid:
			if (spades) {
				for (int i = 0; i < 4; ++i)
					if ((n.bid[(n.dealer + 1 + i) & 3] >= 0) != (i < seat))
						return false;
			} else if (!blackbird) {
				return false;
			} else {
				int in = 0;
				for (bool out : n.passed)
					in += !out;
				if (n.passed[n.turn] || n.high_bid >= rules.max_bid || n.turn == n.bidder)
					return false;
				if (n.bidder >= 0 ? n.passed[n.bidder] || in < 2 : n.passed[n.dealer])
					return false;
			}
			break;
		case Phase::Nest:
			if (!blackbird)
				return false;
			extra = n.bidder;
			hole = 0;
			break;
		case Phase::Name:
			if (!blackbird)
				return false;
			break;
		case Phase::Give:
			if (!hearts || !n.give_dir)
				return false;
			break;
		case Phase::Order1:
			if (!euchre || n.order_calls != seat)
				return false;
			break;
		case Phase::Order2:
			if (!euchre || n.order_calls != seat + 4)
				return false;
			break;
		case Phase::DealerDiscard:
			if (!euchre || !n.picked_up || n.bidder < 0 || n.alone == ((n.dealer + 2) & 3) || n.turn != n.dealer || !within(n.up_card, 0, 51) || !(n.hand[n.dealer] & bit(n.up_card)))
				return false;
			extra = n.dealer;
			hole = 3;
			break;
		case Phase::Play:
		case Phase::Done:
			break;
	}
	if (count(n.hole) != hole)
		return false;

	if (blackbird) {
		if (n.high_bid && (n.high_bid < rules.min_bid || n.high_bid > rules.max_bid || n.high_bid % 5))
			return false;
		if ((n.bidder < 0) != (n.high_bid == 0) || (n.bidder >= 0 && n.bid[n.bidder] != n.high_bid))
			return false;
		for (int b : n.bid)
			if (b != -1 && (b < rules.min_bid || b > n.high_bid || b % 5))
				return false;
		if (n.phase != Phase::Bid && (n.bidder < 0 || (!playing && n.turn != n.bidder)))
			return false;
		if ((n.phase == Phase::Name || playing) && (n.hole & bit(BIRD)))
			return false;
	} else if (spades) {
		if (n.high_bid || n.bidder != -1 || !within(n.bid, 4, playing ? 0 : -1, 13))
			return false;
	} else if (n.high_bid || !blank(n.bid, int16_t(-1))) {
		return false;
	}
	for (int p = 0; p < 4; ++p)
		if (n.blind[p] && (!spades || n.bid[p]))
			return false;

	if (euchre) {
		if (!within(n.up_card, 0, 51) || !(t->deck & bit(n.up_card)) || !within(n.order_calls, 0, 7) || !within(n.picked_up, 0, 1) || (n.alone >= 0 && n.alone != n.bidder))
			return false;
		const bool ordered = n.phase == Phase::DealerDiscard || playing;
		if (ordered ? n.bidder < 0 || !within(n.trump, 0, 3) || (n.trump == n.up_card / 13) != bool(n.picked_up) : n.bidder >= 0 || n.picked_up)
			return false;
		const bool taken = n.picked_up && n.alone != ((n.dealer + 2) & 3);
		if (!taken && !(n.hole & bit(n.up_card)))
			return false;
	} else if (n.up_card != -1 || n.alone != -1 || n.order_calls || n.picked_up) {
		return false;
	}
	const bool named = spades || (playing && blackbird) || (euchre && n.bidder >= 0);
	if (named ? !within(n.trump, spades ? 3 : 0, 3) : n.trump != -1)
		return false;

	if (!within(n.give_dir, 0, hearts ? 3 : 0))
		return false;
	uint64_t gone = 0;
	for (int p = 0; p < 4; ++p) {
		const uint64_t g = n.given[p];
		if (!g)
			continue;
		if (!n.give_dir || count(g) != 3 || (gone & g))
			return false;
		gone |= g;
		if (n.phase == Phase::Give ? p >= n.turn || (g & ~n.hand[p]) : (g & ~n.played & ~n.hand[(p + n.give_dir) & 3]) != 0)
			return false;
	}

	if (!playing) {
		for (int p = 0; p < 4; ++p)
			if (count(n.hand[p]) != size + (p != extra ? 0 : blackbird ? rules.nest : 1))
				return false;
		return !n.played && !n.hist_n && !n.trick_no && !n.trick_count && !n.broken && n.best_player == -1 && n.last_winner == -1 && blank(n.trick, int8_t(-1)) && blank(n.tricks) && blank(n.points) && blank(n.voids) && blank(n.hand_scores);
	}

	if (!within(n.hist_n, 0, 52) || !within(n.hist_player, n.hist_n, 0, 3) || !within(n.hist_card, n.hist_n, 0, t->cards - 1) || count(n.played) != n.hist_n)
		return false;
	TrickGame g(*this);
	g.log = nullptr;
	g.s = n;
	TrickState &r = g.s;
	for (int i = 0; i < n.hist_n; ++i) {
		const uint64_t c = bit(n.hist_card[i]);
		if (!(n.played & c) || (r.hand[n.hist_player[i]] & c))
			return false;
		r.hand[n.hist_player[i]] |= c;
	}
	for (int p = 0; p < 4; ++p) {
		if (count(r.hand[p]) != size)
			return false;
		r.trick[p] = -1;
		r.tricks[p] = 0;
		r.points[p] = 0;
		r.voids[p] = 0;
		r.hand_scores[p] = 0;
	}
	if (!g.active(n.first_leader) || (!hearts && n.first_leader != (g.active((n.dealer + 1) & 3) ? (n.dealer + 1) & 3 : g.next_active((n.dealer + 1) & 3))))
		return false;
	r.phase = Phase::Play;
	r.match_done = false;
	r.played = 0;
	r.hist_n = 0;
	r.trick_no = 0;
	r.trick_count = 0;
	r.best_player = -1;
	r.last_winner = -1;
	r.broken = false;
	r.leader = r.turn = r.first_leader;
	for (int i = 0; i < n.hist_n; ++i) {
		if (r.phase != Phase::Play || r.turn != n.hist_player[i])
			return false;
		g.play_card(n.hist_card[i]);
	}
	if (r.phase != n.phase || r.turn != n.turn || r.leader != n.leader || r.trick_no != n.trick_no || r.trick_count != n.trick_count || r.best_player != n.best_player || r.last_winner != n.last_winner || r.broken != n.broken)
		return false;
	if (!same(r.trick, n.trick) || !same(r.tricks, n.tricks) || !same(r.points, n.points) || !same(r.voids, n.voids))
		return false;
	return (spades && n.phase == Phase::Done) || same(r.hand_scores, n.hand_scores);
}

bool RummyGame::meld_ok(const Meld &m) const {
	if (m.owner >= np || m.run > 1 || m.n < 3 || m.n > (m.run ? 13 : 16) || (!sh && !m.run && m.n > 4) || !within(m.lo, 0, 12) || m.suit > 3 || (!m.run && m.suit) || (m.run && m.lo + m.n > 13))
		return false;
	int wild = 0;
	for (int i = 0; i < m.n; ++i) {
		const int k = kind(m.cards[i]);
		if (std_joker(m.cards[i])) {
			++wild;
			continue;
		}
		if (m.run ? k != m.suit * 13 + m.lo + i : k % 13 != m.lo || wild)
			return false;
	}
	return wild == m.jokers && wild <= joker_limit(m.n) && m.n - wild >= std::max(2, wild);
}

bool RummyGame::valid(const State &n) const {
	if (!seeded(n.rng) || n.phase > MatchDone || !within(n.hand_no, 1, sh ? deals : 32000) || n.meld_n > MAX_MELDS)
		return false;
	if (!within(n.cur, 0, np - 1) || !within(n.asker, -1, np - 1) || !within(n.discarder, -1, np - 1) || !within(n.hand_winner, -1, np - 1) || !within(n.dealer, 0, np - 1))
		return false;
	if (!within(n.score, MAX_PLAYERS, -SCORE_LIMIT, SCORE_LIMIT) || !within(n.hand_score, MAX_PLAYERS, -SCORE_LIMIT, SCORE_LIMIT) || n.reshuffles > 16 || !within(n.turns, 0, TURN_CAP))
		return false;
	if (n.old_valid != (n.reshuffles > 0) || (n.stock_public && (shuffle_again || !n.old_valid)))
		return false;
	if (sh && n.phase == HandDone && n.hand_no >= deals)
		return false;

	CardSet all;
	int total = 0;
	bool known_cards = true;
	uint8_t left[53] = {};
	uint8_t known_kind[53] = {};
	auto take = [&](int c, bool live) {
		if (c >= cards || all.has(c)) {
			known_cards = false;
			return;
		}
		all.set(c);
		++total;
		left[kind(c)] += live;
	};
	for (int i = 0; i < n.stock_n; ++i)
		take(n.stock[i], true);
	for (int i = 0; i < n.disc_n; ++i)
		take(n.disc[i], false);
	for (int i = 0; i < n.meld_n; ++i)
		for (int j = 0; j < n.melds[i].n; ++j)
			take(n.melds[i].cards[j], false);
	for (int p = 0; p < np; ++p)
		for (int i = 0; i < n.hand_n[p]; ++i)
			take(n.hand[p][i], true);
	if (!known_cards || total != cards)
		return false;

	bool owns[MAX_PLAYERS] = {};
	for (int i = 0; i < n.meld_n; ++i) {
		if (!meld_ok(n.melds[i]))
			return false;
		owns[n.melds[i].owner] = true;
	}
	const bool live = n.phase < HandDone;
	const int size = sh ? 11 : np == 2 ? 10 : np <= 4 ? 7 : 6;
	const int most = sh ? buys + (n.hand_no >= 9 ? 1 : 0) : 0;
	for (int p = 0; p < MAX_PLAYERS; ++p) {
		if (p >= np) {
			if (n.hand_n[p] || n.known[p].count() || n.old_hidden[p] || n.thrown[p].n || n.refused[p].n || n.down[p] || n.buys_left[p])
				return false;
			continue;
		}
		if (n.thrown[p].n >= 2 * RING || n.refused[p].n >= 2 * RING || n.buys_left[p] > most)
			return false;
		if (!within(n.thrown[p].c, n.thrown[p].size(), 0, cards - 1) || !within(n.refused[p].c, n.refused[p].size(), 0, cards - 1))
			return false;
		if (n.hand_n[p] < (live ? 1 : 0) || n.hand_n[p] > size + (most - n.buys_left[p]) * (1 + penalty) + 1)
			return false;
		if (owns[p] ? !n.down[p] : sh && n.down[p])
			return false;
		int known = 0;
		int hidden = 0;
		for (int i = 0; i < n.hand_n[p]; ++i) {
			const int c = n.hand[p][i];
			if (n.known[p].has(c)) {
				++known;
				++known_kind[kind(c)];
			} else {
				hidden += n.old_valid && !n.old_cards.has(c);
			}
		}
		if (known != n.known[p].count() || hidden != n.old_hidden[p])
			return false;
	}
	if (!same(left, n.left) || !same(known_kind, n.known_kind))
		return false;

	const Contract need = sh ? shanghai_contract(n.hand_no) : goal;
	if (!within(n.need_sets, 0, need.sets) || !within(n.need_runs, 0, need.runs))
		return false;
	if (!live)
		return true;
	const bool whole = n.need_sets == need.sets && n.need_runs == need.runs;
	const bool none = !n.need_sets && !n.need_runs;
	if (n.partial ? !sh || n.phase != Play || !n.down[n.cur] || whole || none : !whole && !(none && n.phase == Play && n.down[n.cur]))
		return false;
	if ((n.phase == BuyAsk) != (n.asker >= 0) || (n.taken >= 0 && n.phase != Play))
		return false;
	RummyGame g(*this);
	g.log = nullptr;
	g.s = n;
	g.goal = need;
	switch (n.phase) {
		case Draw:
			return n.disc_n >= 1 && n.turns < TURN_CAP && (n.stock_n > 0 || (n.reshuffles < MAX_RESHUFFLES && n.disc_n >= 2));
		case BuyAsk:
			return sh && g.can_buy(n.asker);
		default:
			break;
	}
	if (n.taken != -1 && (n.taken < 0 || n.taken >= cards || !g.holds(n.cur, n.taken)))
		return false;
	return !n.partial || solve_contract(g.masks(n.cur), Contract{ n.need_sets, n.need_runs, need.len }, nullptr, false);
}

bool DiceGame::valid(const State &n) const {
	if (!seeded(n.rng) || n.phase > Done || !within(n.cur, 0, np - 1) || !within(n.finisher, -1, np - 1))
		return false;
	auto points = [](int v, int low) { return within(v, low, SCORE_LIMIT) && v % 50 == 0; };
	if (!points(n.turn_points, 0) || !points(n.kept_points, 0))
		return false;
	int top = n.score[0];
	for (int p = 0; p < MAX_PLAYERS; ++p) {
		if (!points(n.score[p], -SCORE_LIMIT) || n.banked_sum[p] < 0 || n.banked_n[p] < 0 || n.turns[p] < 0)
			return false;
		if (p >= np && (n.score[p] || n.opened[p]))
			return false;
		if (p < np)
			top = std::max(top, n.score[p]);
	}
	uint8_t kept[6] = {};
	uint8_t open[6] = {};
	int first = 0;
	int free = 0;
	int locked = 0;
	for (int i = 0; i < 6; ++i) {
		if (!within(n.dice[i], 1, 6) || n.mark[i] > 2)
			return false;
		free += n.mark[i] == 0;
		locked += n.mark[i] == 2;
		if (n.mark[i] == 1) {
			++first;
			++kept[n.dice[i] - 1];
		}
		if (n.mark[i] != 2)
			++open[n.dice[i] - 1];
	}
	const unsigned everyone = (1u << np) - 1;
	if (n.finisher < 0 ? n.pending || n.sudden || top >= target || n.phase == Done : (n.pending & ~everyone) || (n.phase == Done) != (n.pending == 0))
		return false;
	if (n.finisher >= 0 && n.phase != Done && !(n.pending >> n.cur & 1))
		return false;
	if (locked && !n.turn_points)
		return false;
	switch (n.phase) {
		case MustKeep: {
			if (first || !free || n.kept_points)
				return false;
			for (int f = 0; f < 6; ++f)
				if (open[f] >= 3 || (open[f] && (f == 0 || f == 4)))
					return true;
			return dice_keep_points(open) > 0;
		}
		case Choose:
			return first && n.kept_points == dice_keep_points(kept) && n.kept_points > 0;
		default:
			return !first && !locked && !n.turn_points && !n.kept_points;
	}
}

}
