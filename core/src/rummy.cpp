#include "rummy.h"

#include <algorithm>

namespace nf {

namespace {

constexpr int MAX_RESHUFFLES = 2;
constexpr int TURN_CAP = 400;
constexpr int JOKER = 52;
constexpr unsigned FULL = 0x1FFF;

struct Tables {
	uint8_t kind[2][162];
	uint8_t pts[2][53];
	uint8_t mask_points[8192];
	uint16_t cover[8192];
	float miss_run[16];
	float miss_set[16];
	Tables() {
		for (int c = 0; c < 162; ++c) {
			const int id = c % 54;
			if (id >= 52) {
				kind[0][c] = kind[1][c] = JOKER;
				continue;
			}
			const int suit = id / 13;
			const int rank = id % 13 + 2;
			kind[0][c] = uint8_t(suit * 13 + (rank == 14 ? 0 : rank - 1));
			kind[1][c] = uint8_t(suit * 13 + rank - 2);
		}
		for (int k = 0; k < 52; ++k) {
			const int pos = k % 13;
			pts[0][k] = uint8_t(std::min(pos + 1, 10));
			pts[1][k] = uint8_t(pos == 0 ? 20 : pos <= 7 ? 5 : pos <= 11 ? 10 : 15);
		}
		pts[0][JOKER] = pts[1][JOKER] = 25;
		for (unsigned m = 0; m < 8192; ++m) {
			int sum = 0;
			for (int i = 0; i < 13; ++i)
				if (m >> i & 1)
					sum += pts[0][i];
			mask_points[m] = uint8_t(sum);
			const unsigned t = m & (m >> 1) & (m >> 2);
			cover[m] = uint16_t(t | (t << 1) | (t << 2));
		}
		for (int n = 0; n < 16; ++n) {
			miss_run[n] = n ? 0.85f + 1.7f / float(n) : 3.5f;
			miss_set[n] = n ? 1.58f + 1.2f / float(n) : 3.5f;
		}
	}
};

const Tables T;

struct Taste {
	float points;
	float late;
	float close;
	float near;
	float link;
	float danger;
};
constexpr Taste TASTE[2] = { { 0.036f, 0.066f, 0.27f, 0.095f, 0.8f, 0.22f }, { 0.021f, 0.039f, 0.16f, 0.041f, 1.5f, 0.32f } };

inline int bits(unsigned v) { return __builtin_popcount(v); }
inline int low_bit(unsigned v) { return __builtin_ctz(v); }

inline int real_kind_card(int suit, int pos) { return suit * 13 + (pos == 0 ? 12 : pos - 1); }

struct Solver {
	Contract need;
	bool best;
	bool swaps = false;
	int nodes = 0;
	int best_score = -100000;
	bool found = false;
	ContractPlan cur;
	ContractPlan out;
	int lens[5];
	int len_n = 0;

	bool leaf(const RummyHand &h, int used_score) {
		ContractPlan p = cur;
		int jokers = h.jokers;
		int score = used_score;
		if (need.sets > 0) {
			int8_t rc[13];
			int8_t taken[13] = {};
			for (int r = 0; r < 13; ++r)
				rc[r] = int8_t(h.rank(r));
			for (int i = 0; i < need.sets; ++i) {
				int pick = -1;
				int pick_cost = 9;
				int pick_points = -1;
				for (int r = 0; r < 13; ++r) {
					const int k = taken[r];
					if (2 * (k + 1) > rc[r])
						continue;
					const int cost = std::max(0, 3 * (k + 1) - rc[r]) - std::max(0, 3 * k - rc[r]);
					if (cost < pick_cost || (cost == pick_cost && T.pts[1][r] > pick_points)) {
						pick = r;
						pick_cost = cost;
						pick_points = T.pts[1][r];
					}
				}
				if (pick < 0 || pick_cost > jokers)
					return false;
				jokers -= pick_cost;
				++taken[pick];
				score += pick_points * (3 - pick_cost) - 12 * pick_cost;
			}
			for (int r = 0; r < 13; ++r) {
				int extra = std::max(0, 3 * taken[r] - rc[r]);
				for (int k = 0; k < taken[r]; ++k) {
					ContractPiece &q = p.piece[p.n++];
					q.run = false;
					q.suit = 0;
					q.pos = int8_t(r);
					q.len = 3;
					q.jokers = int8_t(extra > 0 ? 1 : 0);
					extra -= q.jokers;
				}
			}
		}
		if (!found || score > best_score) {
			best_score = score;
			out = p;
		}
		found = true;
		return true;
	}

	unsigned contested(const RummyHand &h, int suit, int runs_left) const {
		if (runs_left > 1)
			return FULL;
		unsigned others = 0;
		for (int i = 0; i < 4; ++i)
			if (i != suit)
				others |= h.p1[i];
		return need.sets ? others : 0;
	}

	bool place(const RummyHand &h, int runs_left, int w, int used_score, int suit, int lo, int len, unsigned natural) {
		RummyHand next = h;
		next.remove(suit, natural);
		const int wild = len - bits(natural);
		next.jokers -= wild;
		ContractPiece &q = cur.piece[cur.n++];
		q.run = true;
		q.suit = int8_t(suit);
		q.pos = int8_t(lo);
		q.len = int8_t(len);
		q.jokers = int8_t(wild);
		q.natural = uint16_t(natural);
		int gained = -12 * wild;
		if (best)
			for (unsigned m = natural; m; m &= m - 1)
				gained += T.pts[1][low_bit(m)];
		const bool stop = search(next, runs_left - 1, w, used_score + gained);
		--cur.n;
		return stop || (found && nodes > 400);
	}

	bool search(const RummyHand &h, int runs_left, int from, int used_score) {
		if (runs_left == 0)
			return leaf(h, used_score) && !best;
		++nodes;
		const int spots = len_n * 52;
		for (int w = from; w < spots; ++w) {
			const int suit = w / (len_n * 13);
			const int rest = w % (len_n * 13);
			const int len = lens[rest / 13];
			const int lo = rest % 13;
			if (lo + len > 13)
				continue;
			const unsigned win = ((1u << len) - 1) << lo;
			const unsigned have = win & h.p1[suit];
			const int room = std::min(h.jokers, joker_limit(len)) - (len - bits(have));
			if (room < 0)
				continue;
			const unsigned spare = swaps && room > 0 ? have & ~unsigned(h.p2[suit]) & contested(h, suit, runs_left) : 0;
			for (unsigned swap = spare;; swap = (swap - 1) & spare) {
				if (bits(swap) <= room && place(h, runs_left, w, used_score, suit, lo, len, have & ~swap))
					return true;
				if (swap == 0)
					break;
			}
		}
		return false;
	}
};

}

int joker_limit(int length) { return length < 3 ? 0 : length < 5 ? 1 : length < 7 ? 2 : length < 10 ? 3 : 4; }

Contract shanghai_contract(int deal) {
	static const Contract list[10] = { { 2, 0, 0 }, { 1, 1, 4 }, { 0, 2, 4 }, { 3, 0, 0 }, { 1, 1, 7 }, { 2, 1, 5 }, { 0, 3, 4 }, { 1, 1, 10 }, { 3, 1, 5 }, { 0, 3, 5 } };
	return list[(deal - 1) % 10];
}

int rummy_points(bool shanghai, int card) { return T.pts[shanghai][T.kind[shanghai][card]]; }

bool solve_contract(const RummyHand &hand, Contract need, ContractPlan *plan, bool best) {
	int size = hand.jokers;
	for (int i = 0; i < 4; ++i)
		size += bits(hand.p1[i]) + bits(hand.p2[i]) + bits(hand.p3[i]);
	if (size < need.sets * 3 + need.runs * need.len)
		return false;
	int least_jokers = 0;
	if (need.runs > 0) {
		int gap = 13;
		for (int i = 0; i < 4; ++i)
			for (int lo = 0; lo + need.len <= 13; ++lo)
				gap = std::min(gap, need.len - bits(hand.p1[i] >> lo & ((1u << need.len) - 1)));
		least_jokers = need.runs * gap;
	}
	if (need.sets > 0) {
		int free_sets = 0;
		int pairs = 0;
		for (int r = 0; r < 13; ++r) {
			const int n = hand.rank(r);
			free_sets += n / 3;
			pairs += n >= 4 ? n : n == 2;
		}
		if (free_sets < need.sets) {
			least_jokers += need.sets - free_sets;
			if (pairs < need.sets - free_sets)
				return false;
		}
	}
	if (least_jokers > hand.jokers)
		return false;
	Solver v;
	v.need = need;
	v.best = best;
	if (need.runs > 0) {
		v.lens[v.len_n++] = need.len;
		for (int step : { 5, 7, 10 })
			if (step > need.len && joker_limit(step) <= hand.jokers)
				v.lens[v.len_n++] = step;
	}
	v.search(hand, need.runs, 0, 0);
	if (!v.found && hand.jokers > 0 && need.runs > 0 && need.runs + need.sets > 1) {
		v.swaps = true;
		v.search(hand, need.runs, 0, 0);
	}
	if (v.found && plan)
		*plan = v.out;
	return v.found;
}

int best_cover(const uint16_t hand[4], int card_bonus, uint16_t runs[4], uint16_t sets[4]) {
	const unsigned a = hand[0], b = hand[1], c = hand[2], d = hand[3];
	const unsigned three = (a & b & c) | (a & b & d) | (a & c & d) | (b & c & d);
	auto weigh = [card_bonus](unsigned m) { return int(T.mask_points[m]) + card_bonus * bits(m); };
	uint16_t left[4] = { hand[0], hand[1], hand[2], hand[3] };
	int best = 0;
	for (int i = 0; i < 4; ++i) {
		runs[i] = T.cover[hand[i]];
		sets[i] = 0;
		best += weigh(runs[i]);
	}
	if (!three)
		return best;
	int ranks[13];
	int n = 0;
	for (unsigned m = three; m; m &= m - 1)
		ranks[n++] = low_bit(m);
	uint16_t picked[4] = {};
	auto go = [&](auto &&self, int i, int gained) -> void {
		if (i == n) {
			int total = gained;
			for (int k = 0; k < 4; ++k)
				total += weigh(T.cover[left[k]]);
			if (total > best) {
				best = total;
				for (int k = 0; k < 4; ++k) {
					runs[k] = T.cover[left[k]];
					sets[k] = picked[k];
				}
			}
			return;
		}
		const unsigned bit = 1u << ranks[i];
		unsigned who = 0;
		for (int k = 0; k < 4; ++k)
			if (hand[k] & bit)
				who |= 1u << k;
		const int each = T.pts[0][ranks[i]] + card_bonus;
		auto use = [&](unsigned group) {
			for (int k = 0; k < 4; ++k)
				if (group >> k & 1) {
					left[k] = uint16_t(left[k] & ~bit);
					picked[k] = uint16_t(picked[k] | bit);
				}
			self(self, i + 1, gained + each * bits(group));
			for (int k = 0; k < 4; ++k)
				if (group >> k & 1) {
					left[k] = uint16_t(left[k] | bit);
					picked[k] = uint16_t(picked[k] & ~bit);
				}
		};
		use(who);
		bool clash = false;
		for (int k = 0; k < 4; ++k)
			clash = clash || (T.cover[hand[k]] & bit);
		if (!clash)
			return;
		if (bits(who) == 4)
			for (int k = 0; k < 4; ++k)
				use(who & ~(1u << k));
		self(self, i + 1, gained);
	};
	go(go, 0, 0);
	return best;
}

RummyGame::RummyGame(bool shanghai, int players, const Options &options) :
		sh(shanghai), np(players) {
	np = std::clamp(np, sh ? 3 : 2, sh ? 5 : MAX_PLAYERS);
	cards = sh ? (np == 5 ? 162 : 108) : 52;
	target = std::max(1, option(options, "target", 100));
	bonus = option(options, "rummy_bonus", 1) != 0;
	shuffle_again = sh || option(options, "reshuffle", 0) != 0;
	deals = std::clamp(option(options, "deals", 10), 1, 10);
	buys = std::clamp(option(options, "buys", 3), 0, 6);
	penalty = std::clamp(option(options, "buy_penalty", 1), 0, 3);
	goal = shanghai_contract(1);
	std::memset(static_cast<void *>(&s), 0, sizeof(s));
	s.phase = MatchDone;
	s.taken = -1;
	s.hand_winner = -1;
}

std::unique_ptr<Game> RummyGame::clone() const {
	auto g = std::make_unique<RummyGame>(*this);
	g->log = nullptr;
	return g;
}

void RummyGame::assign(const Game &o) {
	const RummyGame &g = static_cast<const RummyGame &>(o);
	std::vector<Event> *keep = log;
	*this = g;
	log = keep;
}

int RummyGame::kind(int card) const { return T.kind[sh][card]; }
int RummyGame::points(int card) const { return T.pts[sh][T.kind[sh][card]]; }

void RummyGame::start_match(uint64_t seed) {
	std::memset(static_cast<void *>(&s), 0, sizeof(s));
	s.rng = Rng(seed);
	s.dealer = int8_t(s.rng.below(uint32_t(np)));
	deal();
}

void RummyGame::next_hand() {
	if (s.phase != HandDone)
		return;
	s.dealer = int8_t((s.dealer + 1) % np);
	deal();
}

void RummyGame::deal() {
	++s.hand_no;
	if (sh)
		goal = shanghai_contract(s.hand_no);
	const int size = sh ? 11 : np == 2 ? 10 : np <= 4 ? 7 : 6;
	s.stock_n = 0;
	for (int c = 0; c < cards; ++c)
		s.stock[s.stock_n++] = uint8_t(c);
	s.rng.shuffle(s.stock, s.stock_n);
	s.disc_n = 0;
	s.meld_n = 0;
	s.old_cards = CardSet();
	s.old_valid = false;
	s.stock_public = false;
	s.reshuffles = 0;
	s.turns = 0;
	s.hand_winner = -1;
	std::memset(s.known_kind, 0, sizeof(s.known_kind));
	std::memset(s.left, 0, sizeof(s.left));
	for (int c = 0; c < cards; ++c)
		++s.left[kind(c)];
	if (log)
		emit(Ev::HandStart, s.dealer, s.hand_no);
	for (int i = 0; i < np; ++i) {
		const int p = (s.dealer + 1 + i) % np;
		s.hand_n[p] = uint8_t(size);
		s.known[p] = CardSet();
		s.old_hidden[p] = 0;
		s.down[p] = false;
		s.acted_before[p] = false;
		s.buys_left[p] = uint8_t(sh ? buys + (s.hand_no >= 9 ? 1 : 0) : 0);
		s.thrown[p].n = 0;
		s.refused[p].n = 0;
		std::memset(&s.seen[p], 0, sizeof(Seen));
		s.hand_score[p] = 0;
		for (int k = 0; k < size; ++k)
			s.hand[p][k] = s.stock[--s.stock_n];
		if (log)
			emit(Ev::Deal, p, size, 0, std::vector<int>(s.hand[p], s.hand[p] + size));
	}
	const int up = s.stock[--s.stock_n];
	s.disc[s.disc_n++] = uint8_t(up);
	--s.left[kind(up)];
	if (log)
		emit(Ev::TurnUp, -1, 0, 0, { up });
	s.discarder = -1;
	begin_turn((s.dealer + 1) % np);
}

void RummyGame::begin_turn(int p) {
	s.cur = int8_t(p);
	s.asker = -1;
	s.taken = -1;
	s.partial = false;
	s.need_sets = int8_t(goal.sets);
	s.need_runs = int8_t(goal.runs);
	s.phase = Draw;
	s.acted_before[p] = s.down[p];
	if (s.turns >= TURN_CAP || (s.stock_n == 0 && (s.reshuffles >= MAX_RESHUFFLES || s.disc_n < 2)))
		end_hand(-1, true);
}

int RummyGame::turn() const {
	if (s.phase >= HandDone)
		return -1;
	return s.phase == BuyAsk ? s.asker : s.cur;
}

void RummyGame::reshuffle() {
	const int k = s.disc_n - 1;
	if (k <= 0)
		return;
	const uint8_t top = s.disc[k];
	s.old_cards = CardSet();
	for (int i = 0; i < k; ++i) {
		const int c = s.disc[k - 1 - i];
		s.stock[i] = uint8_t(c);
		s.old_cards.set(c);
		++s.left[kind(c)];
	}
	s.stock_n = int16_t(k);
	if (shuffle_again)
		s.rng.shuffle(s.stock, k);
	s.stock_public = !shuffle_again;
	s.disc[0] = top;
	s.disc_n = 1;
	s.old_valid = true;
	for (int p = 0; p < np; ++p)
		s.old_hidden[p] = int16_t(s.hand_n[p] - s.known[p].count());
	++s.reshuffles;
	if (log)
		emit(Ev::Reshuffle, -1, k, shuffle_again ? 1 : 0);
}

int RummyGame::draw_one(int p) {
	if (s.stock_n == 0)
		reshuffle();
	const int c = s.stock[--s.stock_n];
	s.hand[p][s.hand_n[p]++] = uint8_t(c);
	if (s.stock_public) {
		s.known[p].set(c);
		++s.known_kind[kind(c)];
	}
	return c;
}

void RummyGame::take_top(int p) {
	const int c = s.disc[--s.disc_n];
	s.hand[p][s.hand_n[p]++] = uint8_t(c);
	++s.left[kind(c)];
	s.known[p].set(c);
	++s.known_kind[kind(c)];
}

void RummyGame::take_out(int p, int card) {
	int i = 0;
	while (s.hand[p][i] != card)
		++i;
	--s.hand_n[p];
	for (; i < s.hand_n[p]; ++i)
		s.hand[p][i] = s.hand[p][i + 1];
	if (s.known[p].has(card)) {
		s.known[p].clear(card);
		--s.known_kind[kind(card)];
	} else if (s.old_valid && !s.old_cards.has(card)) {
		--s.old_hidden[p];
	}
	--s.left[kind(card)];
	if (s.taken == card)
		s.taken = -1;
}

void RummyGame::finish_draw() {
	const int c = draw_one(s.cur);
	s.phase = Play;
	if (log)
		emit(Ev::DrawStock, s.cur, 0, 0, { c });
}

bool RummyGame::can_buy(int p) const {
	if (p == s.cur || p == s.discarder || s.down[p] || s.buys_left[p] == 0 || s.disc_n < 1)
		return false;
	return s.stock_n + std::max(0, s.disc_n - 2) >= penalty + 1;
}

void RummyGame::advance_buy(int from) {
	for (int i = from; i < np; ++i) {
		const int p = (s.cur + i) % np;
		if (can_buy(p)) {
			s.phase = BuyAsk;
			s.asker = int8_t(p);
			return;
		}
	}
	s.asker = -1;
	finish_draw();
}

void RummyGame::end_hand(int winner, bool blocked) {
	int value[MAX_PLAYERS] = {};
	for (int p = 0; p < np; ++p) {
		for (int i = 0; i < s.hand_n[p]; ++i)
			value[p] += points(s.hand[p][i]);
		s.hand_score[p] = 0;
	}
	s.phase = HandDone;
	int worth = 0;
	bool doubled = false;
	if (sh) {
		for (int p = 0; p < np; ++p) {
			s.hand_score[p] = value[p];
			s.score[p] += value[p];
		}
	} else {
		if (blocked) {
			int low = 0;
			for (int p = 1; p < np; ++p)
				if (value[p] < value[low])
					low = p;
			int same = 0;
			for (int p = 0; p < np; ++p)
				same += value[p] == value[low];
			winner = same == 1 ? low : -1;
		}
		if (winner >= 0) {
			for (int p = 0; p < np; ++p)
				worth += value[p] - (blocked ? value[winner] : 0);
			doubled = bonus && !blocked && !s.acted_before[winner];
			if (doubled)
				worth *= 2;
			s.hand_score[winner] = worth;
			s.score[winner] += worth;
		}
	}
	s.hand_winner = int8_t(winner);
	bool done = false;
	if (sh) {
		done = s.hand_no >= deals;
	} else {
		int top = s.score[0];
		int count = 0;
		for (int p = 1; p < np; ++p)
			top = std::max(top, s.score[p]);
		for (int p = 0; p < np; ++p)
			count += s.score[p] == top;
		done = top >= target && count == 1;
	}
	if (done)
		s.phase = MatchDone;
	if (log) {
		emit(Ev::HandEnd, winner, winner, blocked ? 2 : doubled ? 1 : 0);
		if (done) {
			View v;
			view(v);
			emit(Ev::MatchEnd, v.winners.empty() ? -1 : v.winners[0], v.winners.empty() ? -1 : v.winners[0], 0, v.winners);
		}
	}
}

void RummyGame::after_table(int p) {
	if (s.hand_n[p] == 0)
		end_hand(p, false);
}

bool RummyGame::holds(int p, int card) const {
	for (int i = 0; i < s.hand_n[p]; ++i)
		if (s.hand[p][i] == card)
			return true;
	return false;
}

bool RummyGame::may_discard(int p, int card) const { return card != s.taken || s.hand_n[p] == 1; }

bool RummyGame::parse_meld(const Move &m, Meld &out) const {
	if (m.n < 3 || m.n > 16)
		return false;
	int wild[16];
	int wild_n = 0;
	int nat[16];
	int nat_n = 0;
	for (int i = 0; i < m.n; ++i) {
		if (m.c[i] >= cards)
			return false;
		for (int j = 0; j < i; ++j)
			if (m.c[j] == m.c[i])
				return false;
		if (kind(m.c[i]) == JOKER)
			wild[wild_n++] = m.c[i];
		else
			nat[nat_n++] = m.c[i];
	}
	if (wild_n > joker_limit(m.n) || nat_n < 2 || nat_n < wild_n)
		return false;
	std::sort(nat, nat + nat_n, [this](int a, int b) { return kind(a) != kind(b) ? kind(a) < kind(b) : a < b; });
	const int suit = kind(nat[0]) / 13;
	const int pos = kind(nat[0]) % 13;
	bool same_rank = true;
	bool same_suit = true;
	for (int i = 1; i < nat_n; ++i) {
		same_rank = same_rank && kind(nat[i]) % 13 == pos;
		same_suit = same_suit && kind(nat[i]) / 13 == suit && kind(nat[i]) != kind(nat[i - 1]);
	}
	out = Meld();
	out.n = m.n;
	out.jokers = uint8_t(wild_n);
	if (same_rank) {
		out.run = 0;
		out.suit = 0;
		out.lo = int8_t(pos);
		int k = 0;
		for (int i = 0; i < nat_n; ++i)
			out.cards[k++] = uint8_t(nat[i]);
		for (int i = 0; i < wild_n; ++i)
			out.cards[k++] = uint8_t(wild[i]);
		return true;
	}
	if (!same_suit || m.n > 13)
		return false;
	int lo = pos;
	int hi = kind(nat[nat_n - 1]) % 13;
	const int spare = m.n - (hi - lo + 1);
	if (spare < 0)
		return false;
	int up = m.a & 1 ? std::max(0, spare - lo) : std::min(spare, 12 - hi);
	hi += up;
	lo -= spare - up;
	if (lo < 0 || hi > 12)
		return false;
	out.run = 1;
	out.suit = uint8_t(suit);
	out.lo = int8_t(lo);
	int w = 0;
	int k = 0;
	for (int at = lo; at <= hi; ++at) {
		if (k < nat_n && kind(nat[k]) % 13 == at)
			out.cards[at - lo] = uint8_t(nat[k++]);
		else
			out.cards[at - lo] = uint8_t(wild[w++]);
	}
	return true;
}

bool RummyGame::lay_ok(const Meld &m, int card) const {
	const int k = kind(card);
	if (k == JOKER) {
		if (m.n >= (m.run ? 13 : 16) || m.jokers + 1 > joker_limit(m.n + 1))
			return false;
		return m.jokers + 1 <= m.n - m.jokers;
	}
	if (!m.run)
		return k % 13 == m.lo && m.n < 16;
	return k / 13 == m.suit && (k % 13 == m.lo - 1 || k % 13 == m.lo + m.n);
}

int RummyGame::lay_side(const Meld &m, const Move &move) const {
	if (!m.run)
		return 1;
	const int k = kind(move.c[0]);
	if (k != JOKER)
		return k % 13 == m.lo + m.n ? 1 : 0;
	int side = move.n == 2 ? move.c[1] : 1;
	if (side == 1 && m.lo + m.n > 12)
		side = move.n == 2 ? -1 : 0;
	if (side == 0 && m.lo == 0)
		side = -1;
	return side;
}

bool RummyGame::is_legal(const Move &m) const {
	if (s.phase >= HandDone)
		return false;
	const int p = turn();
	switch (m.type) {
		case Mt::DrawStock:
			return s.phase == Draw && (s.stock_n > 0 || s.disc_n >= 2);
		case Mt::DrawDiscard:
			return s.phase == Draw && s.disc_n > 0;
		case Mt::Buy:
		case Mt::Decline:
			return s.phase == BuyAsk;
		case Mt::Discard:
			return s.phase == Play && !s.partial && m.n == 1 && holds(p, m.c[0]) && may_discard(p, m.c[0]);
		case Mt::LayOff: {
			if (s.phase != Play || s.partial || m.n < 1 || m.n > 2 || m.a >= s.meld_n || !holds(p, m.c[0]))
				return false;
			if (sh && !s.down[p])
				return false;
			const Meld &t = s.melds[m.a];
			if (m.n == 2 && (kind(m.c[0]) != JOKER || !t.run || m.c[1] > 1))
				return false;
			return lay_ok(t, m.c[0]) && lay_side(t, m) >= 0;
		}
		case Mt::Meld: {
			if (s.phase != Play || s.meld_n >= MAX_MELDS)
				return false;
			for (int i = 0; i < m.n && i < 16; ++i)
				if (!holds(p, m.c[i]))
					return false;
			Meld t;
			if (!parse_meld(m, t))
				return false;
			if (!sh)
				return t.run || t.n <= 4;
			if (s.down[p] && !s.partial)
				return false;
			Contract need{ s.need_sets, s.need_runs, goal.len };
			if (t.run) {
				if (need.runs == 0 || t.n < need.len)
					return false;
				--need.runs;
			} else {
				if (need.sets == 0)
					return false;
				--need.sets;
			}
			RummyHand h;
			for (int i = 0; i < s.hand_n[p]; ++i) {
				const int c = s.hand[p][i];
				bool used = false;
				for (int j = 0; j < m.n; ++j)
					used = used || m.c[j] == c;
				if (used)
					continue;
				const int k = kind(c);
				if (k == JOKER)
					++h.jokers;
				else
					h.add(k / 13, k % 13);
			}
			return solve_contract(h, need, nullptr, false);
		}
		default:
			return false;
	}
}

void RummyGame::note_discard(int p, int card) {
	if (!log)
		return;
	float score[MAX_HAND];
	discard_scores(p, score);
	float top = -1e9f;
	float mine = 0;
	for (int i = 0; i < s.hand_n[p]; ++i) {
		if (may_discard(p, s.hand[p][i]))
			top = std::max(top, score[i]);
		if (s.hand[p][i] == card)
			mine = score[i];
	}
	Seen &v = s.seen[p];
	v.discards += 1;
	v.regret += std::clamp(top - mine, 0.0f, 4.0f);
	const RummyHand h = masks(p);
	if (sh) {
		if (!s.down[p] && solve_contract(h, goal, nullptr, false)) {
			v.hold_chances += 1;
			v.holds += 1;
		}
	} else {
		uint16_t runs[4], sets[4];
		if (best_cover(h.p1, 0, runs, sets) > 0) {
			v.hold_chances += 1;
			v.holds += 1;
		}
	}
}

void RummyGame::apply(const Move &m) {
	const int p = turn();
	switch (m.type) {
		case Mt::DrawStock: {
			if (log)
				s.seen[p].draws += 1;
			if (s.disc_n > 0)
				s.refused[p].push(s.disc[s.disc_n - 1]);
			if (sh)
				advance_buy(1);
			else
				finish_draw();
			break;
		}
		case Mt::DrawDiscard: {
			if (log) {
				s.seen[p].draws += 1;
				s.seen[p].picks += 1;
			}
			take_top(p);
			s.taken = s.hand[p][s.hand_n[p] - 1];
			s.phase = Play;
			if (log)
				emit(Ev::DrawDiscard, p, 0, 0, { int(s.taken) });
			break;
		}
		case Mt::Buy: {
			--s.buys_left[p];
			take_top(p);
			std::vector<int> got;
			if (log) {
				s.seen[p].buy_chances += 1;
				s.seen[p].buys += 1;
				got.push_back(s.hand[p][s.hand_n[p] - 1]);
			}
			for (int i = 0; i < penalty; ++i) {
				const int c = draw_one(p);
				if (log)
					got.push_back(c);
			}
			if (log)
				emit(Ev::Buy, p, s.buys_left[p], 0, std::move(got));
			s.asker = -1;
			finish_draw();
			break;
		}
		case Mt::Decline: {
			if (log) {
				s.seen[p].buy_chances += 1;
				emit(Ev::Pass, p);
			}
			s.refused[p].push(s.disc[s.disc_n - 1]);
			advance_buy((p - s.cur + np) % np + 1);
			break;
		}
		case Mt::Meld: {
			Meld t;
			parse_meld(m, t);
			t.owner = uint8_t(p);
			if (log && (!sh || !s.partial))
				s.seen[p].hold_chances += 1;
			for (int i = 0; i < t.n; ++i)
				take_out(p, t.cards[i]);
			s.melds[s.meld_n++] = t;
			if (sh) {
				if (t.run)
					--s.need_runs;
				else
					--s.need_sets;
				s.partial = s.need_runs > 0 || s.need_sets > 0;
			}
			s.down[p] = true;
			if (log)
				emit(Ev::Meld, p, s.meld_n - 1, t.run, std::vector<int>(t.cards, t.cards + t.n));
			after_table(p);
			break;
		}
		case Mt::LayOff: {
			Meld &t = s.melds[m.a];
			const int side = lay_side(t, m);
			const int c = m.c[0];
			take_out(p, c);
			if (t.run && side == 0) {
				for (int i = t.n; i > 0; --i)
					t.cards[i] = t.cards[i - 1];
				t.cards[0] = uint8_t(c);
				--t.lo;
			} else {
				int at = t.n;
				if (!t.run && kind(c) != JOKER)
					for (; at > 0 && kind(t.cards[at - 1]) == JOKER; --at)
						t.cards[at] = t.cards[at - 1];
				t.cards[at] = uint8_t(c);
			}
			++t.n;
			if (kind(c) == JOKER)
				++t.jokers;
			s.down[p] = true;
			if (log)
				emit(Ev::LayOff, p, m.a, side, { c });
			after_table(p);
			break;
		}
		case Mt::Discard: {
			const int c = m.c[0];
			note_discard(p, c);
			take_out(p, c);
			s.disc[s.disc_n++] = uint8_t(c);
			s.thrown[p].push(c);
			s.discarder = int8_t(p);
			++s.turns;
			if (log)
				emit(Ev::Discard, p, 0, 0, { c });
			if (s.hand_n[p] == 0)
				end_hand(p, false);
			else
				begin_turn((p + 1) % np);
			break;
		}
		default:
			break;
	}
}

RummyHand RummyGame::masks(int p) const {
	RummyHand h;
	for (int i = 0; i < s.hand_n[p]; ++i) {
		const int k = kind(s.hand[p][i]);
		if (k == JOKER)
			++h.jokers;
		else
			h.add(k / 13, k % 13);
	}
	return h;
}

RummyGame::Live RummyGame::live_for(int p) const {
	Live l;
	for (int k = 0; k < 53; ++k)
		l.c[k] = int8_t(s.left[k] - s.known_kind[k]);
	for (int i = 0; i < s.hand_n[p]; ++i) {
		const int c = s.hand[p][i];
		if (!s.known[p].has(c))
			--l.c[kind(c)];
	}
	for (int k = 0; k < 53; ++k)
		l.c[k] = l.c[k] < 0 ? int8_t(0) : l.c[k];
	for (int r = 0; r < 13; ++r)
		l.rank[r] = int8_t(l.c[r] + l.c[13 + r] + l.c[26 + r] + l.c[39 + r]);
	return l;
}

RummyGame::Table RummyGame::table() const {
	Table t = {};
	unsigned ranks = 0;
	for (int i = 0; i < s.meld_n; ++i) {
		const Meld &m = s.melds[i];
		if (m.run) {
			const unsigned ends = (m.lo > 0 ? 1u << (m.lo - 1) : 0u) | (1u << (m.lo + m.n));
			t.run_end[m.suit] = uint16_t(t.run_end[m.suit] | (ends & FULL));
		} else if (m.n < (sh ? 16 : 4)) {
			ranks |= 1u << m.lo;
		}
		if (sh && m.jokers < joker_limit(m.n + 1) && m.n < (m.run ? 13 : 16))
			t.joker = true;
	}
	for (int i = 0; i < 4; ++i)
		t.nat[i] = uint16_t(ranks | t.run_end[i]);
	return t;
}

int RummyGame::lay_target(int card) const {
	for (int i = 0; i < s.meld_n; ++i)
		if (lay_ok(s.melds[i], card))
			return i;
	return -1;
}

int RummyGame::split(const RummyHand &h, const Table &t, uint16_t runs[4], uint16_t sets[4], uint16_t lay[4]) const {
	uint16_t able[4];
	bool any = false;
	for (int i = 0; i < 4; ++i) {
		unsigned chain = h.p1[i] & t.run_end[i];
		for (unsigned grow = chain; grow;) {
			grow = ((chain << 1) | (chain >> 1)) & h.p1[i] & ~chain;
			chain |= grow;
		}
		able[i] = uint16_t(chain | (h.p1[i] & t.nat[i]));
		any = any || able[i];
	}
	best_cover(h.p1, 3, runs, sets);
	int rest = 0;
	for (int i = 0; i < 4; ++i) {
		const unsigned held = h.p1[i] & ~unsigned(runs[i] | sets[i]);
		lay[i] = uint16_t(able[i] & held);
		rest += bits(held & ~unsigned(lay[i]));
	}
	if (!any || rest <= 1)
		return rest;
	uint16_t bare[4], runs2[4], sets2[4];
	for (int i = 0; i < 4; ++i)
		bare[i] = uint16_t(h.p1[i] & ~able[i]);
	best_cover(bare, 3, runs2, sets2);
	int rest2 = 0;
	for (int i = 0; i < 4; ++i)
		rest2 += bits(bare[i] & ~unsigned(runs2[i] | sets2[i]));
	if (rest2 < rest) {
		rest = rest2;
		for (int i = 0; i < 4; ++i) {
			runs[i] = runs2[i];
			sets[i] = sets2[i];
			lay[i] = able[i];
		}
	}
	return rest;
}

int RummyGame::cover_melds(const uint16_t runs[4], const uint16_t sets[4], Move *out) const {
	int n = 0;
	unsigned ranks = 0;
	for (int i = 0; i < 4; ++i) {
		ranks |= sets[i];
		for (unsigned m = runs[i]; m;) {
			const int lo = low_bit(m);
			Move v = Move::of(Mt::Meld);
			for (int at = lo; at < 13 && (m >> at & 1); ++at) {
				v.add(real_kind_card(i, at));
				m &= ~(1u << at);
			}
			v.sort();
			out[n++] = v;
		}
	}
	for (; ranks; ranks &= ranks - 1) {
		const int r = low_bit(ranks);
		Move v = Move::of(Mt::Meld);
		for (int i = 0; i < 4; ++i)
			if (sets[i] >> r & 1)
				v.add(real_kind_card(i, r));
		v.sort();
		out[n++] = v;
	}
	return n;
}

Move RummyGame::contract_meld(int p, const ContractPiece &piece) const {
	Move v = Move::of(Mt::Meld);
	int wild = piece.jokers;
	int same = piece.len - piece.jokers;
	unsigned win = piece.natural;
	for (int i = 0; i < s.hand_n[p]; ++i) {
		const int c = s.hand[p][i];
		const int k = kind(c);
		if (k == JOKER) {
			if (wild > 0) {
				--wild;
				v.add(c);
			}
		} else if (piece.run) {
			if (k / 13 == piece.suit && (win >> (k % 13) & 1)) {
				win &= ~(1u << (k % 13));
				v.add(c);
			}
		} else if (k % 13 == piece.pos && same > 0) {
			--same;
			v.add(c);
		}
	}
	if (piece.run && !(piece.natural >> piece.pos & 1) && (piece.natural >> (piece.pos + piece.len - 1) & 1))
		v.a = 1;
	v.sort();
	return v;
}

RummyGame::Plan RummyGame::plan(const RummyHand &h, const Live &l, int size) const {
	Plan out;
	out.cost = 1e9f;
	std::memset(out.used, 0, sizeof(out.used));
	out.set_ranks = 0;
	const int total = goal.sets * 3 + goal.runs * goal.len;
	const float shortage = 0.7f * float(std::max(0, total - size));

	auto settle = [&](float cost, int miss, int fillable) {
		const int use = std::min(h.jokers, fillable);
		return use > 0 ? cost - float(use) * cost / float(miss) : cost;
	};

	int rc[13] = {};
	if (goal.sets)
		for (int r = 0; r < 13; ++r)
			rc[r] = h.rank(r);

	struct SetPick {
		float cost;
		int miss;
		unsigned ranks;
	};
	auto one_set = [&](int have, int r, int &miss) {
		if (have >= 3) {
			miss = 0;
			return 0.0f;
		}
		miss = 3 - have;
		const float each = T.miss_set[l.rank[r]];
		return have == 2 ? each : have == 1 ? 2.1f * each : 3.4f * each;
	};
	auto pick_sets = [&](const int *count) {
		float top[3] = { 1e6f, 1e6f, 1e6f };
		int miss[3] = { 3, 3, 3 };
		int rank[3] = { 0, 0, 0 };
		auto offer = [&](float cost, int m, int r) {
			int i = goal.sets - 1;
			if (cost >= top[i])
				return;
			for (; i > 0 && top[i - 1] > cost; --i) {
				top[i] = top[i - 1];
				miss[i] = miss[i - 1];
				rank[i] = rank[i - 1];
			}
			top[i] = cost;
			miss[i] = m;
			rank[i] = r;
		};
		for (int r = 0; r < 13; ++r) {
			int m;
			const float c = one_set(count[r], r, m);
			offer(c, m, r);
			if (count[r] >= 4) {
				const float d = one_set(count[r] - 3, r, m);
				offer(d, m, r);
			}
		}
		SetPick v = { 0, 0, 0 };
		for (int i = 0; i < goal.sets; ++i) {
			v.cost += top[i];
			v.miss += miss[i];
			v.ranks |= 1u << rank[i];
		}
		return v;
	};
	auto fill_of_sets = [&](const SetPick &v) { return std::min(v.miss, goal.sets); };

	if (goal.runs == 0) {
		const SetPick v = pick_sets(rc);
		out.cost = settle(v.cost, v.miss, fill_of_sets(v)) + shortage;
		out.set_ranks = uint16_t(v.ranks);
		return out;
	}

	const int len = goal.len;
	const int cap = joker_limit(len);
	const int spots = 14 - len;
	const unsigned base = (1u << len) - 1;
	float window[4][10];
	int8_t gaps[4][10];
	for (int i = 0; i < 4; ++i) {
		float pre[14];
		pre[0] = 0;
		for (int r = 0; r < 13; ++r)
			pre[r + 1] = pre[r] + ((h.p1[i] >> r & 1) ? 0.0f : T.miss_run[l.c[i * 13 + r]]);
		for (int w = 0; w < spots; ++w) {
			window[i][w] = pre[w + len] - pre[w];
			gaps[i][w] = int8_t(len - bits(h.p1[i] & (base << w)));
		}
	}

	if (goal.runs == 1) {
		for (int i = 0; i < 4; ++i) {
			for (int w = 0; w < spots; ++w) {
				const float mine = settle(window[i][w], gaps[i][w], std::min<int>(gaps[i][w], cap));
				if (mine + shortage >= out.cost)
					continue;
				const unsigned used = h.p1[i] & (base << w);
				int count[13];
				std::memcpy(count, rc, sizeof(count));
				for (unsigned m = used; m; m &= m - 1)
					--count[low_bit(m)];
				const SetPick v = pick_sets(count);
				const float cost = settle(window[i][w] + v.cost, gaps[i][w] + v.miss, std::min<int>(gaps[i][w], cap) + fill_of_sets(v)) + shortage;
				if (cost < out.cost) {
					out.cost = cost;
					std::memset(out.used, 0, sizeof(out.used));
					out.used[i] = uint16_t(used);
					out.set_ranks = uint16_t(v.ranks);
				}
			}
		}
		return out;
	}

	struct Part {
		float cost;
		int miss;
		int fill;
		unsigned used;
	};
	Part one[4], two[4];
	for (int i = 0; i < 4; ++i) {
		one[i] = { 1e6f, 9, 0, 0 };
		two[i] = { 1e6f, 9, 0, 0 };
		for (int w = 0; w < spots; ++w)
			if (window[i][w] < one[i].cost)
				one[i] = { window[i][w], gaps[i][w], std::min<int>(gaps[i][w], cap), h.p1[i] & (base << w) };
		if (bits(h.p1[i]) + bits(h.p2[i]) < len - 1)
			continue;
		for (int a = 0; a < spots; ++a)
			for (int b = a; b < spots; ++b) {
				float cost = window[i][a] + window[i][b];
				if (cost >= two[i].cost)
					continue;
				int extra = 0;
				for (unsigned m = (base << a) & (base << b) & h.p1[i] & ~h.p2[i]; m; m &= m - 1) {
					cost += T.miss_run[l.c[i * 13 + low_bit(m)]];
					++extra;
				}
				if (cost < two[i].cost)
					two[i] = { cost, gaps[i][a] + gaps[i][b] + extra, std::min<int>(gaps[i][a], cap) + std::min<int>(gaps[i][b] + extra, cap), h.p1[i] & ((base << a) | (base << b)) };
			}
	}
	auto consider = [&](std::initializer_list<std::pair<int, const Part *>> parts) {
		float cost = 0;
		int miss = 0;
		int fill = 0;
		for (auto &q : parts) {
			cost += q.second->cost;
			miss += q.second->miss;
			fill += q.second->fill;
		}
		cost = settle(cost, miss, fill) + shortage;
		if (cost >= out.cost)
			return;
		out.cost = cost;
		std::memset(out.used, 0, sizeof(out.used));
		for (auto &q : parts)
			out.used[q.first] = uint16_t(out.used[q.first] | q.second->used);
	};
	for (int a = 0; a < 4; ++a) {
		if (goal.runs == 2) {
			consider({ { a, &two[a] } });
			for (int b = a + 1; b < 4; ++b)
				consider({ { a, &one[a] }, { b, &one[b] } });
		} else {
			for (int b = 0; b < 4; ++b) {
				if (b != a)
					consider({ { a, &two[a] }, { b, &one[b] } });
				if (b > a)
					for (int c = b + 1; c < 4; ++c)
						consider({ { a, &one[a] }, { b, &one[b] }, { c, &one[c] } });
			}
		}
	}
	return out;
}

float RummyGame::potential(const RummyHand &h, const Live &l, const Table &t, int suit, int pos) const {
	const unsigned mine = h.p1[suit];
	const int8_t *c = l.c + suit * 13;
	const int others = h.rank(pos) - (mine >> pos & 1);
	auto live = [c](int i) { return i >= 0 && i < 13 ? float(c[i]) : 0.0f; };
	float v = 0.1f * float(l.rank[pos]) + 0.08f * (live(pos - 1) + live(pos + 1));
	if (others > 0)
		v += float(l.rank[pos]);
	const unsigned wide = mine << 2;
	const bool a2 = wide >> pos & 1;
	const bool a1 = wide >> (pos + 1) & 1;
	const bool b1 = wide >> (pos + 3) & 1;
	const bool b2 = wide >> (pos + 4) & 1;
	if (a1)
		v += live(pos - 2) + live(pos + 1);
	if (b1)
		v += live(pos - 1) + live(pos + 2);
	if (a2 && !a1)
		v += live(pos - 1);
	if (b2 && !b1)
		v += live(pos + 1);
	const unsigned ends = unsigned(t.run_end[suit]) << 1;
	if (ends >> pos & 1)
		v += 0.8f * live(pos - 1);
	if (ends >> (pos + 2) & 1)
		v += 0.8f * live(pos + 1);
	return v;
}

int RummyGame::least_other_hand(int p) const {
	int low = 99;
	for (int i = 0; i < np; ++i)
		if (i != p)
			low = std::min<int>(low, s.hand_n[i]);
	return low;
}

void RummyGame::discard_scores(int p, float *out) const {
	const int n = s.hand_n[p];
	const RummyHand h = masks(p);
	const Live l = live_for(p);
	const Table t = table();
	const int nx = (p + 1) % np;
	uint16_t near_known[4] = {};
	unsigned rank_known = 0;
	for (int w = 0; w < 3; ++w)
		for (uint64_t m = s.known[nx].w[w]; m; m &= m - 1) {
			const int k = kind(w * 64 + __builtin_ctzll(m));
			if (k == JOKER)
				continue;
			const unsigned b = 1u << (k % 13);
			rank_known |= b;
			near_known[k / 13] = uint16_t(near_known[k / 13] | b);
		}
	unsigned safe_ranks = 0;
	uint16_t safe_suit[4] = {};
	for (int i = 0; i < s.thrown[nx].size(); ++i) {
		const int k = kind(s.thrown[nx].recent(i));
		if (k == JOKER)
			continue;
		safe_ranks |= 1u << (k % 13);
		safe_suit[k / 13] = uint16_t(safe_suit[k / 13] | 1u << (k % 13));
	}
	auto danger = [&](int suit, int pos) {
		float d = 0;
		const unsigned b = 1u << pos;
		if (rank_known & b)
			d += 1.3f;
		if (near_known[suit] & ((b << 1) | (b >> 1)))
			d += 1.0f;
		if (near_known[suit] & ((b << 2) | (b >> 2)))
			d += 0.5f;
		if (safe_ranks & b)
			d -= 0.5f;
		if (safe_suit[suit] & ((b << 1) | (b >> 1)))
			d -= 0.4f;
		if ((!sh || s.down[nx]) && (t.nat[suit] & b))
			d += 2.5f;
		return d;
	};
	const int least = least_other_hand(p);

	if (!sh) {
		uint16_t runs[4], sets[4], lay[4];
		split(h, t, runs, sets, lay);
		const float progress = s.reshuffles ? 1.0f : 1.0f - float(s.stock_n) / float(52 - np * 7);
		const Taste &w = TASTE[np > 2];
		const float heat = w.points + w.late * progress + (least <= 2 ? w.close : least <= 4 ? w.near : 0.0f);
		for (int i = 0; i < n; ++i) {
			const int k = kind(s.hand[p][i]);
			const int suit = k / 13;
			const int pos = k % 13;
			const unsigned b = 1u << pos;
			float v = heat * float(T.pts[0][k]) - w.link * potential(h, l, t, suit, pos) - w.danger * danger(suit, pos);
			if (sets[suit] & b) {
				const int count = bits(unsigned(sets[0] >> pos & 1) | unsigned(sets[1] >> pos & 1) << 1 | unsigned(sets[2] >> pos & 1) << 2 | unsigned(sets[3] >> pos & 1) << 3);
				v -= count > 3 ? 2.0f : 7.0f;
			} else if (runs[suit] & b) {
				const unsigned without = runs[suit] & ~b;
				v -= T.cover[without] == without ? 2.0f : 7.0f;
			} else if (lay[suit] & b) {
				v -= 5.0f;
			}
			out[i] = v;
		}
		return;
	}

	int down = 0;
	for (int i = 0; i < np; ++i)
		down += i != p && s.down[i];
	if (s.down[p]) {
		for (int i = 0; i < n; ++i) {
			const int k = kind(s.hand[p][i]);
			if (k == JOKER) {
				out[i] = -6.0f;
				continue;
			}
			const unsigned ends = unsigned(t.nat[k / 13]);
			const unsigned b = 1u << (k % 13);
			out[i] = 0.12f * float(T.pts[1][k]) - 0.15f * danger(k / 13, k % 13) - ((ends & b) ? 5.0f : (ends & ((b << 1) | (b >> 1))) ? 0.6f : 0.0f);
		}
		return;
	}
	const Plan pl = plan(h, l, n);
	uint16_t used[4];
	std::memcpy(used, pl.used, sizeof(used));
	int set_left[13];
	for (int r = 0; r < 13; ++r)
		set_left[r] = (pl.set_ranks >> r & 1) ? 3 : 0;
	if (goal.sets > 1)
		for (int r = 0; r < 13; ++r)
			if (set_left[r] && h.rank(r) > 4)
				set_left[r] = 6;
	const float heat = 0.087f + 0.085f * float(down) + 0.03f * std::min(1.0f, float(s.turns) / float(np * 12)) + (least <= 3 ? 0.06f : 0.0f);
	for (int i = 0; i < n; ++i) {
		const int k = kind(s.hand[p][i]);
		if (k == JOKER) {
			out[i] = -20.0f;
			continue;
		}
		const int suit = k / 13;
		const int pos = k % 13;
		const unsigned b = 1u << pos;
		float v = heat * float(T.pts[1][k]) - 0.12f * danger(suit, pos);
		if (used[suit] & b) {
			used[suit] = uint16_t(used[suit] & ~b);
			v -= 6.0f;
		} else if (set_left[pos] > 0) {
			--set_left[pos];
			v -= 6.0f;
		} else {
			if (goal.sets) {
				const int same = h.rank(pos) - 1;
				v -= 0.45f * float(std::min(same, 2)) + 0.03f * float(l.rank[pos]);
			}
			if (goal.runs) {
				const unsigned others = h.p1[suit] & ~b;
				const unsigned reach = pos >= 3 ? 0x7Fu << (pos - 3) : 0x7Fu >> (3 - pos);
				v -= 0.51f * float(bits(others & reach));
				if (h.p2[suit] & b)
					v += goal.sets ? 0.1f : 0.8f;
			}
		}
		out[i] = v;
	}
}

float RummyGame::draw_score(int p, const Profile &who) const {
	if (s.disc_n == 0)
		return -50.0f;
	const int top = s.disc[s.disc_n - 1];
	const int k = kind(top);
	const float lean = 2.0f * float(who.pickup_rate - 0.35);
	const Table t = table();
	RummyHand h = masks(p);
	if (!sh) {
		const int suit = k / 13;
		const int pos = k % 13;
		if (t.nat[suit] >> pos & 1)
			return 5.0f;
		uint16_t runs[4], sets[4];
		const int before = best_cover(h.p1, 3, runs, sets);
		const Live l = live_for(p);
		h.add(suit, pos);
		const int after = best_cover(h.p1, 3, runs, sets);
		if (after > before)
			return 5.0f;
		return -2.6f + 0.3f * potential(h, l, t, suit, pos) - 0.12f * float(T.pts[0][k]) + lean;
	}
	if (s.down[p]) {
		if (k == JOKER)
			return t.joker ? 6.0f : -2.0f;
		return (t.nat[k / 13] >> (k % 13) & 1) ? 5.0f : -5.0f;
	}
	if (k == JOKER)
		return 8.0f;
	const Live l = live_for(p);
	const int size = s.hand_n[p] + 1;
	const float before = plan(h, l, size).cost;
	h.add(k / 13, k % 13);
	const float after = plan(h, l, size).cost;
	return 7.0f * (before - after - 0.5f) + lean;
}

float RummyGame::buy_score(int p, const Profile &who) const {
	const int k = kind(s.disc[s.disc_n - 1]);
	if (k == JOKER)
		return 7.0f;
	RummyHand h = masks(p);
	const Live l = live_for(p);
	const int size = s.hand_n[p] + 1;
	const float before = plan(h, l, size).cost;
	h.add(k / 13, k % 13);
	const float after = plan(h, l, size + 1 + penalty).cost;
	int down = 0;
	for (int i = 0; i < np; ++i)
		down += i != p && s.down[i];
	const int least = least_other_hand(p);
	float v = 6.0f * (before - after - 1.05f) + 0.37f * std::min(before, 3.0f) + 1.5f * float(who.aggression);
	v -= float(down) * (0.28f + 0.39f * after);
	v -= 0.6f * float(penalty - 1);
	if (least <= 3 && after > 0.6f)
		v -= 3.0f;
	return v;
}

float RummyGame::hold_chance(int p, int rest, const Profile &who) const {
	if (sh || !bonus || s.down[p])
		return 0.0f;
	const int least = least_other_hand(p);
	if (rest > 3 || least < 5 || (!s.reshuffles && s.stock_n < 8) || s.reshuffles)
		return 0.02f * float(who.hold_rate) / 0.3f;
	return float(who.hold_rate) * (rest == 2 ? 3.0f : 0.35f);
}

bool RummyGame::find_lay(int p, Move &out) const {
	const Table t = table();
	int wild = -1;
	for (int i = 0; i < s.hand_n[p]; ++i) {
		const int c = s.hand[p][i];
		const int k = kind(c);
		if (k == JOKER) {
			wild = c;
			continue;
		}
		if (t.nat[k / 13] >> (k % 13) & 1) {
			const int at = lay_target(c);
			if (at >= 0) {
				out = Move::card(Mt::LayOff, c, at);
				return true;
			}
		}
	}
	if (wild < 0 || !t.joker)
		return false;
	int first = -1;
	const RummyHand h = masks(p);
	for (int i = 0; i < s.meld_n; ++i) {
		const Meld &m = s.melds[i];
		if (!lay_ok(m, wild))
			continue;
		if (first < 0)
			first = i;
		if (!m.run)
			continue;
		const int hi = m.lo + m.n;
		const bool up = hi + 1 <= 12 && (h.p1[m.suit] >> (hi + 1) & 1);
		const bool under = m.lo >= 2 && (h.p1[m.suit] >> (m.lo - 2) & 1);
		if (up || under) {
			out = Move::card(Mt::LayOff, wild, i);
			out.add(up ? 1 : 0);
			return true;
		}
	}
	if (first < 0)
		return false;
	out = Move::card(Mt::LayOff, wild, first);
	return true;
}

void RummyGame::candidates(std::vector<Move> &out) const {
	out.clear();
	const int p = turn();
	if (p < 0)
		return;
	if (s.phase == BuyAsk) {
		out.push_back(Move::of(Mt::Decline));
		out.push_back(Move::of(Mt::Buy));
		return;
	}
	if (s.phase == Draw) {
		if (s.stock_n > 0 || s.disc_n >= 2)
			out.push_back(Move::of(Mt::DrawStock));
		if (s.disc_n > 0)
			out.push_back(Move::of(Mt::DrawDiscard));
		return;
	}
	const RummyHand h = masks(p);
	if (sh) {
		if (s.partial || !s.down[p]) {
			ContractPlan pl;
			if (solve_contract(h, Contract{ s.need_sets, s.need_runs, goal.len }, &pl, true))
				out.push_back(contract_meld(p, pl.piece[0]));
			if (s.partial)
				return;
		} else {
			Move lay;
			if (find_lay(p, lay)) {
				out.push_back(lay);
				for (int i = 0; i < s.hand_n[p]; ++i) {
					const int c = s.hand[p][i];
					if (c == lay.c[0] || kind(c) == JOKER)
						continue;
					const int at = lay_target(c);
					if (at >= 0)
						out.push_back(Move::card(Mt::LayOff, c, at));
				}
			}
		}
	} else {
		const Table t = table();
		uint16_t runs[4], sets[4], lay[4];
		split(h, t, runs, sets, lay);
		Move melds[8];
		const int n = cover_melds(runs, sets, melds);
		for (int i = 0; i < n; ++i)
			out.push_back(melds[i]);
		uint16_t runs2[4], sets2[4];
		uint16_t none[4] = {};
		unsigned three = 0;
		for (int r = 0; r < 13; ++r)
			if (h.rank(r) >= 3)
				three |= 1u << r;
		for (int i = 0; i < 4; ++i) {
			runs2[i] = T.cover[h.p1[i]];
			sets2[i] = uint16_t(h.p1[i] & three);
		}
		for (int pass = 0; pass < 2; ++pass) {
			const int extra = cover_melds(pass ? none : runs2, pass ? sets2 : none, melds);
			for (int i = 0; i < extra; ++i)
				if (std::find(out.begin(), out.end(), melds[i]) == out.end())
					out.push_back(melds[i]);
		}
		for (int i = 0; i < s.hand_n[p]; ++i) {
			const int c = s.hand[p][i];
			const int k = kind(c);
			if (t.nat[k / 13] >> (k % 13) & 1) {
				const int at = lay_target(c);
				if (at >= 0)
					out.push_back(Move::card(Mt::LayOff, c, at));
			}
		}
	}
	float score[MAX_HAND];
	discard_scores(p, score);
	int order[MAX_HAND];
	int n = 0;
	for (int i = 0; i < s.hand_n[p]; ++i) {
		const int c = s.hand[p][i];
		if (!may_discard(p, c))
			continue;
		bool twin = false;
		for (int j = 0; j < n; ++j)
			twin = twin || kind(s.hand[p][order[j]]) == kind(c);
		if (!twin)
			order[n++] = i;
	}
	std::sort(order, order + n, [&score](int a, int b) { return score[a] != score[b] ? score[a] > score[b] : a < b; });
	n = std::min(n, 8);
	for (int i = 0; i < n; ++i)
		out.push_back(Move::card(Mt::Discard, s.hand[p][order[i]]));
}

void RummyGame::priors(const std::vector<Move> &moves, std::vector<float> &logits, const Profile &who) const {
	logits.assign(moves.size(), 0.0f);
	const int p = turn();
	if (p < 0 || moves.empty())
		return;
	const float heat = 1.0f / float(std::clamp(who.temperature, 0.3, 3.0));
	if (s.phase == Draw || s.phase == BuyAsk) {
		const float v = std::clamp(s.phase == Draw ? draw_score(p, who) : buy_score(p, who), -4.0f, 4.0f) * heat;
		for (size_t i = 0; i < moves.size(); ++i)
			if (moves[i].type == Mt::DrawDiscard || moves[i].type == Mt::Buy)
				logits[i] = v;
		return;
	}
	float score[MAX_HAND];
	bool scored = false;
	float top = -1e9f;
	float table_bonus = 0;
	Move first = Move::of(Mt::None);
	for (const Move &m : moves) {
		if (m.type == Mt::Discard && !scored) {
			discard_scores(p, score);
			scored = true;
			for (int i = 0; i < s.hand_n[p]; ++i)
				if (may_discard(p, s.hand[p][i]))
					top = std::max(top, score[i]);
		}
		if (m.type == Mt::Meld && first.type == Mt::None)
			first = m;
	}
	if (!sh) {
		uint16_t runs[4], sets[4], lay[4];
		const int rest = split(masks(p), table(), runs, sets, lay);
		table_bonus = rest <= 1 ? 7.0f : 3.0f;
		if (rest > 1 && !s.down[p])
			table_bonus = std::max(-1.0f, 3.0f - 8.0f * hold_chance(p, rest, who));
	} else {
		table_bonus = 4.0f;
	}
	for (size_t i = 0; i < moves.size(); ++i) {
		const Move &m = moves[i];
		if (m.type == Mt::Meld) {
			logits[i] = table_bonus - (m == first ? 0.0f : 0.8f);
		} else if (m.type == Mt::LayOff) {
			logits[i] = table_bonus - 0.4f;
		} else if (m.type == Mt::Discard) {
			for (int j = 0; j < s.hand_n[p]; ++j)
				if (s.hand[p][j] == m.c[0])
					logits[i] = std::max(-6.0f, 1.7f * (score[j] - top) * heat);
		}
	}
}

Move RummyGame::rollout_move(Rng &rng, const Profile &who) const {
	const int p = turn();
	const float temper = float(std::clamp(who.temperature, 0.2, 3.0));
	auto coin = [&](float v) {
		if (v > 4.0f)
			return true;
		if (v < -4.0f)
			return false;
		const double u = rng.unit();
		return u * (1.0 + std::exp(-double(v) / (0.5 * temper))) < 1.0;
	};
	if (s.phase == BuyAsk)
		return Move::of(coin(buy_score(p, who)) ? Mt::Buy : Mt::Decline);
	if (s.phase == Draw) {
		if (s.disc_n == 0 || (s.stock_n == 0 && s.disc_n < 2))
			return Move::of(s.disc_n == 0 ? Mt::DrawStock : Mt::DrawDiscard);
		return Move::of(coin(draw_score(p, who)) ? Mt::DrawDiscard : Mt::DrawStock);
	}
	if (sh) {
		if (s.partial || !s.down[p]) {
			ContractPlan pl;
			if (solve_contract(masks(p), Contract{ s.need_sets, s.need_runs, goal.len }, &pl, true))
				return contract_meld(p, pl.piece[0]);
		} else {
			Move lay;
			if (find_lay(p, lay))
				return lay;
		}
	} else {
		const RummyHand h = masks(p);
		uint16_t runs[4], sets[4], lay[4];
		const Table t = table();
		const int rest = split(h, t, runs, sets, lay);
		const unsigned melded = runs[0] | runs[1] | runs[2] | runs[3] | sets[0] | sets[1] | sets[2] | sets[3];
		const unsigned laid = lay[0] | lay[1] | lay[2] | lay[3];
		if ((melded || laid) && (rest <= 1 || s.down[p] || rng.unit() >= double(hold_chance(p, rest, who)))) {
			if (melded) {
				Move out[8];
				cover_melds(runs, sets, out);
				return out[0];
			}
			for (int i = 0; i < 4; ++i)
				if (const unsigned m = lay[i] & t.nat[i]) {
					const int c = real_kind_card(i, low_bit(m));
					return Move::card(Mt::LayOff, c, lay_target(c));
				}
		}
	}
	float score[MAX_HAND];
	discard_scores(p, score);
	int pick = 0;
	float top = -1e9f;
	for (int i = 0; i < s.hand_n[p]; ++i) {
		if (!may_discard(p, s.hand[p][i]))
			continue;
		const float v = score[i] + 0.7f * temper * float(rng.unit());
		if (v > top) {
			top = v;
			pick = i;
		}
	}
	return Move::card(Mt::Discard, s.hand[p][pick]);
}

void RummyGame::determinize(int observer, Rng &rng) {
	CardSet seen;
	for (int i = 0; i < s.disc_n; ++i)
		seen.set(s.disc[i]);
	for (int i = 0; i < s.meld_n; ++i)
		for (int j = 0; j < s.melds[i].n; ++j)
			seen.set(s.melds[i].cards[j]);
	if (s.stock_public)
		for (int i = 0; i < s.stock_n; ++i)
			seen.set(s.stock[i]);
	for (int i = 0; i < s.hand_n[observer]; ++i)
		seen.set(s.hand[observer][i]);
	int slots = 0;
	int old_slots = 0;
	int hidden[MAX_PLAYERS] = {};
	for (int p = 0; p < np; ++p) {
		if (p == observer)
			continue;
		for (int w = 0; w < 3; ++w)
			seen.w[w] |= s.known[p].w[w];
		hidden[p] = s.hand_n[p] - s.known[p].count();
		slots += hidden[p];
		old_slots += s.old_hidden[p];
	}
	uint8_t held[MAX_CARDS];
	uint8_t fresh[MAX_CARDS];
	int held_n = 0;
	int fresh_n = 0;
	for (int c = 0; c < cards; ++c) {
		if (seen.has(c))
			continue;
		if (s.old_valid && !s.old_cards.has(c))
			held[held_n++] = uint8_t(c);
		else
			fresh[fresh_n++] = uint8_t(c);
	}
	const bool pooled = !s.old_valid || held_n != old_slots;
	if (pooled) {
		while (held_n > 0)
			fresh[fresh_n++] = held[--held_n];
	}
	rng.shuffle(held, held_n);
	rng.shuffle(fresh, fresh_n);
	for (int i = 1; i < np; ++i) {
		const int p = (observer + i) % np;
		int n = 0;
		uint8_t next[MAX_HAND];
		for (int j = 0; j < s.hand_n[p]; ++j)
			if (s.known[p].has(s.hand[p][j]))
				next[n++] = s.hand[p][j];
		int from_held = pooled ? 0 : s.old_hidden[p];
		for (int j = 0; j < hidden[p]; ++j)
			next[n++] = from_held-- > 0 ? held[--held_n] : fresh[--fresh_n];
		std::memcpy(s.hand[p], next, size_t(n));
		if (pooled && s.old_valid) {
			s.old_hidden[p] = 0;
			for (int j = 0; j < n; ++j)
				s.old_hidden[p] += !s.known[p].has(next[j]) && !s.old_cards.has(next[j]);
		}
	}
	if (!s.stock_public) {
		s.stock_n = int16_t(fresh_n);
		std::memcpy(s.stock, fresh, size_t(fresh_n));
	}
	if (s.partial && s.cur != observer) {
		s.partial = false;
		s.need_sets = 0;
		s.need_runs = 0;
	}
	s.rng = Rng(rng.next());
}

void RummyGame::forget(int observer, double chance, Rng &rng) {
	for (int p = 0; p < np; ++p) {
		if (p == observer)
			continue;
		for (int i = 0; i < s.hand_n[p]; ++i) {
			const int c = s.hand[p][i];
			if (!s.known[p].has(c) || c == s.taken || rng.unit() >= chance)
				continue;
			s.known[p].clear(c);
			--s.known_kind[kind(c)];
			if (s.old_valid && !s.old_cards.has(c))
				++s.old_hidden[p];
		}
	}
	if (s.stock_public && rng.unit() < chance)
		s.stock_public = false;
}

double RummyGame::contract_likelihood(int p, const RummyHand &h, double pickup, double sharp) const {
	Live l;
	for (int k = 0; k < 53; ++k)
		l.c[k] = 2;
	for (int r = 0; r < 13; ++r)
		l.rank[r] = 6;
	const int size = s.hand_n[p] + 1;
	const double base = plan(h, l, size).cost;
	const double wait = std::min(1.0, double(s.thrown[p].size()) / 5.0);
	double total = -0.3 * wait * std::max(0.0, base - 3.0);
	if (base < 0.05 && s.thrown[p].size() > 0)
		total -= 2.5 * sharp;
	auto unwanted = [&](const Ring &ring, double weight) {
		double age = 1.0;
		for (int i = 0; i < std::min(ring.size(), 4); ++i, age *= 0.8) {
			const int k = kind(ring.recent(i));
			if (k == JOKER)
				continue;
			RummyHand more = h;
			more.add(k / 13, k % 13);
			total -= weight * age * sharp * std::max(0.0, base - double(plan(more, l, size).cost));
		}
	};
	unwanted(s.thrown[p], 0.9);
	unwanted(s.refused[p], 0.4 + 0.8 * pickup);
	for (int w = 0; w < 3; ++w)
		for (uint64_t m = s.known[p].w[w]; m; m &= m - 1) {
			const int k = kind(w * 64 + __builtin_ctzll(m));
			if (k == JOKER)
				continue;
			RummyHand less = h;
			less.remove(k / 13, 1u << (k % 13));
			if (double(plan(less, l, size).cost) - base < 0.3)
				total -= 1.2 * (1.0 - pickup) * sharp;
		}
	return total;
}

double RummyGame::log_likelihood(int observer, const Profiles &profiles) const {
	double total = 0;
	for (int p = 0; p < np; ++p) {
		if (p == observer || (sh && s.down[p]))
			continue;
		const Profile &who = profiles[size_t(p)];
		const double sharp = 1.0 / std::clamp(who.temperature, 0.5, 3.0);
		const double pickup = std::clamp(who.pickup_rate, 0.05, 0.9);
		const RummyHand h = masks(p);
		if (sh) {
			total += contract_likelihood(p, h, pickup, sharp);
			continue;
		}
		auto link = [&](int k, int self) {
			const int suit = k / 13;
			const int pos = k % 13;
			const int same = h.rank(pos) - self;
			const unsigned wide = unsigned(h.p1[suit]) << 2;
			const int beside = int(wide >> (pos + 1) & 1) + int(wide >> (pos + 3) & 1);
			const int gap = int(wide >> pos & 1) + int(wide >> (pos + 4) & 1);
			return std::min(same, 3) + beside + 0.5 * gap;
		};
		auto completes = [&](int k, int self) {
			const int suit = k / 13;
			const int pos = k % 13;
			if (h.rank(pos) - self >= 2)
				return true;
			const unsigned with = h.p1[suit] | (1u << pos);
			return bool(T.cover[with] >> pos & 1);
		};
		double age = 1.0;
		for (int i = 0; i < s.thrown[p].size(); ++i, age *= 0.82) {
			const int k = kind(s.thrown[p].recent(i));
			total -= 0.45 * age * sharp * std::min(link(k, 0), 3.0);
			if (completes(k, 0))
				total -= 1.0 * age * sharp;
		}
		age = 1.0;
		for (int i = 0; i < s.refused[p].size(); ++i, age *= 0.82) {
			const int k = kind(s.refused[p].recent(i));
			if (completes(k, 0))
				total -= 2.2 * age * sharp;
			else
				total -= 0.6 * pickup * age * sharp * std::min(link(k, 0), 3.0);
		}
		for (int w = 0; w < 3; ++w)
			for (uint64_t m = s.known[p].w[w]; m; m &= m - 1) {
				const int k = kind(w * 64 + __builtin_ctzll(m));
				if (s.stock_public)
					continue;
				if (completes(k, 1))
					continue;
				const double tie = link(k, 1);
				total -= (tie >= 1.0 ? 0.5 : tie > 0 ? 0.9 : 1.8) * (1.0 - pickup) * sharp;
			}
		if (s.thrown[p].size() > 0 && !(p == s.cur && s.phase == Play)) {
			uint16_t runs[4], sets[4];
			if (best_cover(h.p1, 0, runs, sets) > 0)
				total += std::log(std::clamp(who.hold_rate * (s.down[p] ? 0.4 : 1.0), 0.05, 0.9));
		}
	}
	return total;
}

void RummyGame::utilities(double *out) const {
	double w[MAX_PLAYERS];
	double sum = 0;
	if (s.phase == MatchDone) {
		int best = s.score[0];
		for (int p = 1; p < np; ++p)
			best = sh ? std::min(best, s.score[p]) : std::max(best, s.score[p]);
		for (int p = 0; p < np; ++p) {
			w[p] = s.score[p] == best ? 1.0 : 0.0;
			sum += w[p];
		}
	} else if (sh) {
		const double spread = 45.0 * std::sqrt(double(std::max(1, deals - s.hand_no)));
		for (int p = 0; p < np; ++p) {
			w[p] = 1.0;
			for (int q = 0; q < np; ++q)
				if (q != p)
					w[p] *= 1.0 / (1.0 + std::exp(-1.7 * (s.score[q] - s.score[p]) / (spread * 1.41)));
			sum += w[p];
		}
	} else {
		const double step = np == 2 ? 13.0 : np == 3 ? 29.0 : 44.0;
		double need[MAX_PLAYERS];
		for (int p = 0; p < np; ++p)
			need[p] = std::max(0.15, double(target - s.score[p]) / step);
		for (int p = 0; p < np; ++p) {
			w[p] = 1.0;
			for (int q = 0; q < np; ++q)
				if (q != p)
					w[p] *= 1.0 / (1.0 + std::exp(-1.6 * (need[q] - need[p]) / std::sqrt(need[p] + need[q])));
			sum += w[p];
		}
	}
	for (int p = 0; p < np; ++p)
		out[p] = w[p] / sum;
}

void RummyGame::learn(Profiles &profiles) const {
	for (int p = 0; p < np; ++p) {
		Profile &v = profiles[size_t(p)];
		const Seen &o = s.seen[p];
		if (o.draws > 0)
			Profile::blend(v.pickup_rate, o.picks / o.draws, std::min(0.3, 0.02 * double(o.draws)));
		if (o.hold_chances > 0)
			Profile::blend(v.hold_rate, o.holds / o.hold_chances, std::min(0.3, 0.05 * double(o.hold_chances)));
		if (o.discards > 0)
			Profile::blend(v.temperature, std::clamp(0.4 + 0.9 * double(o.regret / o.discards), 0.3, 3.0), std::min(0.3, 0.02 * double(o.discards)));
		if (sh) {
			if (o.buy_chances > 0)
				Profile::blend(v.aggression, std::clamp(2.0 * double(o.buys / o.buy_chances) - 0.5, -1.0, 1.0), std::min(0.3, 0.03 * double(o.buy_chances)));
		} else if (o.hold_chances > 0) {
			Profile::blend(v.aggression, 0.5 - double(o.holds / o.hold_chances), std::min(0.2, 0.04 * double(o.hold_chances)));
		}
		v.hands += 1;
		if (s.phase == MatchDone) {
			double u[MAX_PLAYERS];
			utilities(u);
			v.matches += 1;
			v.wins += u[p];
		}
	}
}

void RummyGame::refresh_counts() {
	std::memset(s.left, 0, sizeof(s.left));
	std::memset(s.known_kind, 0, sizeof(s.known_kind));
	for (int i = 0; i < s.stock_n; ++i)
		++s.left[kind(s.stock[i])];
	for (int p = 0; p < np; ++p) {
		CardSet keep;
		for (int i = 0; i < s.hand_n[p]; ++i) {
			const int c = s.hand[p][i];
			++s.left[kind(c)];
			if (s.known[p].has(c)) {
				keep.set(c);
				++s.known_kind[kind(c)];
			}
		}
		s.known[p] = keep;
	}
}

void RummyGame::view(View &v) const {
	v = View();
	static const char *names[] = { "draw", "play", "buy", "hand_over", "match_over" };
	v.phase = names[s.phase];
	v.turn = turn();
	v.dealer = s.dealer;
	v.hand_no = s.hand_no;
	v.contract = sh ? s.hand_no : 0;
	v.up_card = s.disc_n ? s.disc[s.disc_n - 1] : -1;
	v.stock = s.stock_n;
	v.hand_over = hand_over();
	v.match_over = match_over();
	if (sh) {
		if (goal.sets)
			v.contract_text = std::to_string(goal.sets) + (goal.sets == 1 ? " set" : " sets");
		if (goal.runs) {
			if (goal.sets)
				v.contract_text += ", ";
			v.contract_text += std::to_string(goal.runs) + (goal.runs == 1 ? " run of " : " runs of ") + std::to_string(goal.len);
		}
	}
	int best = s.score[0];
	for (int p = 1; p < np; ++p)
		best = sh ? std::min(best, s.score[p]) : std::max(best, s.score[p]);
	for (int p = 0; p < np; ++p) {
		if (v.match_over && s.score[p] == best)
			v.winners.push_back(p);
		v.scores.push_back(s.score[p]);
		v.hand_scores.push_back(s.hand_score[p]);
		v.buys_left.push_back(s.buys_left[p]);
		v.team.push_back(p);
		v.hands.emplace_back(s.hand[p], s.hand[p] + s.hand_n[p]);
	}
	v.discards.assign(s.disc, s.disc + s.disc_n);
	for (int i = 0; i < s.meld_n; ++i) {
		const Meld &m = s.melds[i];
		MeldView t;
		t.owner = m.owner;
		t.run = m.run;
		t.cards.assign(m.cards, m.cards + m.n);
		v.melds.push_back(std::move(t));
	}
}

}
