#include "trick_game.h"

#include <algorithm>

namespace nf {

namespace {

constexpr int BIRD = 56;
constexpr uint64_t bit(int c) { return uint64_t(1) << c; }
inline int count(uint64_t m) { return __builtin_popcountll(m); }
inline int first(uint64_t m) { return __builtin_ctzll(m); }
inline double sigmoid(double x) { return 1.0 / (1.0 + std::exp(-x)); }

template <class F>
inline void each(uint64_t m, F f) {
	while (m) {
		f(first(m));
		m &= m - 1;
	}
}

inline std::vector<int> to_list(uint64_t m) {
	std::vector<int> v;
	each(m, [&](int c) { v.push_back(c); });
	return v;
}

inline Move multi(Mt type, uint64_t m) {
	Move mv = Move::of(type);
	each(m, [&](int c) { mv.add(c); });
	return mv;
}

inline uint64_t move_mask(const Move &m) {
	uint64_t r = 0;
	for (int i = 0; i < m.n; ++i)
		if (m.c[i] < 64)
			r |= bit(m.c[i]);
	return r;
}

inline float gumbel(Rng &rng) {
	const double u = rng.unit() * 0.999998 + 1e-6;
	return float(-std::log(-std::log(u)));
}

constexpr int QS = 3 * 13 + 10;
constexpr int KS = QS + 1;
constexpr int AS = QS + 2;
constexpr int C2 = 0;
constexpr int JD = 13 + 9;

}

std::shared_ptr<const Tables> TrickGame::build_tables(Kind kind, int ruleset) {
	auto t = std::make_shared<Tables>();
	const bool bird = kind == Kind::Blackbird;
	t->cards = bird ? 57 : 52;
	t->suit_size = bird ? 14 : 13;
	for (int c = 0; c < t->cards; ++c) {
		if (bird) {
			const int number = c % 14 + 1;
			const bool in = c == BIRD || number >= 5 || (number == 1 && ruleset >= 1) || ruleset == 2;
			if (in)
				t->deck |= bit(c);
			if (c == BIRD)
				t->points[c] = 20;
			else if (number == 1)
				t->points[c] = ruleset >= 1 ? 15 : 0;
			else if (number == 5)
				t->points[c] = 5;
			else if (number == 10 || number == 14)
				t->points[c] = 10;
		} else {
			const int rank = c % 13 + 2;
			if (kind != Kind::Euchre || rank >= 9)
				t->deck |= bit(c);
			if (kind == Kind::Hearts)
				t->points[c] = c / 13 == 2 ? 1 : (c == QS ? 13 : 0);
		}
	}
	for (int trump = -1; trump < 4; ++trump) {
		const int k = trump + 1;
		for (int c = 0; c < t->cards; ++c) {
			int suit = c / t->suit_size;
			int rank = 0;
			if (bird) {
				if (c == BIRD) {
					suit = trump;
					rank = 30;
				} else {
					rank = c % 14 + 1;
					if (rank == 1)
						rank = 15;
				}
			} else {
				rank = c % 13 + 2;
				if (kind == Kind::Euchre && trump >= 0 && rank == 11) {
					if (suit == trump)
						rank = 17;
					else if (suit == 3 - trump) {
						rank = 16;
						suit = trump;
					}
				}
			}
			t->esuit[k][c] = int8_t(suit);
			t->rank[k][c] = int8_t(rank);
			if (suit >= 0 && (t->deck & bit(c)))
				t->mask[k][suit] |= bit(c);
		}
		for (int c = 0; c < t->cards; ++c) {
			if (t->esuit[k][c] < 0)
				continue;
			each(t->mask[k][t->esuit[k][c]], [&](int o) {
				if (t->rank[k][o] > t->rank[k][c])
					t->higher[k][c] |= bit(o);
			});
		}
	}
	return t;
}

TrickGame::TrickGame(Kind kind, const Options &o) {
	s.kind = kind;
	switch (kind) {
		case Kind::Blackbird:
			rules.ruleset = option(o, "ruleset", 0);
			rules.min_bid = rules.ruleset == 0 ? 70 : 100;
			rules.max_bid = rules.ruleset == 0 ? 120 : 180;
			rules.target = option(o, "target", rules.ruleset == 0 ? 300 : 500);
			break;
		case Kind::Spades:
			rules.target = option(o, "target", 500);
			rules.blind_nil = option(o, "blind_nil", 1) != 0;
			rules.bags = option(o, "bags", 1) != 0;
			break;
		case Kind::Hearts:
			rules.target = option(o, "target", 100);
			rules.moon = option(o, "moon", 0);
			rules.jack_diamonds = option(o, "jack_diamonds", 0) != 0;
			rules.open_first = option(o, "open_first", 0) != 0;
			break;
		case Kind::Euchre:
			rules.target = option(o, "target", 10);
			rules.stick_dealer = option(o, "stick_dealer", 1) != 0;
			break;
	}
	t = build_tables(kind, rules.ruleset);
}

std::unique_ptr<Game> TrickGame::clone() const {
	auto g = std::make_unique<TrickGame>(*this);
	g->log = nullptr;
	return g;
}

void TrickGame::assign(const Game &o) {
	const auto &g = static_cast<const TrickGame &>(o);
	s = g.s;
	if (t != g.t) {
		t = g.t;
		rules = g.rules;
	}
}

bool TrickGame::beats(int c, int best) const {
	if (higher(best) & bit(c))
		return true;
	return s.trump >= 0 && esuit(c) == s.trump && esuit(best) != s.trump;
}

int TrickGame::next_active(int p) const {
	do
		p = (p + 1) & 3;
	while (!active(p));
	return p;
}

void TrickGame::start_match(uint64_t seed) {
	const Kind kind = s.kind;
	s = TrickState();
	s.kind = kind;
	s.rng = Rng(seed);
	s.dealer = int8_t(s.rng.below(4));
	deal();
}

void TrickGame::next_hand() {
	if (s.match_done || s.phase != Phase::Done)
		return;
	s.dealer = int8_t((s.dealer + 1) & 3);
	deal();
}

void TrickGame::deal() {
	TrickState n;
	n.kind = s.kind;
	n.dealer = s.dealer;
	n.rng = s.rng;
	n.hand_no = s.hand_no + 1;
	for (int i = 0; i < 4; ++i) {
		n.scores[i] = s.scores[i];
		n.bags[i] = s.bags[i];
	}
	s = n;

	int cards[64];
	int total = 0;
	each(t->deck, [&](int c) { cards[total++] = c; });
	s.rng.shuffle(cards, total);
	const int hole = s.kind == Kind::Blackbird ? rules.nest : (s.kind == Kind::Euchre ? 4 : 0);
	s.hand_size = int8_t((total - hole) / 4);
	int at = 0;
	for (int i = 0; i < s.hand_size; ++i)
		for (int p = 1; p <= 4; ++p)
			s.hand[(s.dealer + p) & 3] |= bit(cards[at++]);
	while (at < total)
		s.hole |= bit(cards[at++]);

	emit(Ev::HandStart, s.dealer, s.hand_no);
	if (log)
		for (int p = 1; p <= 4; ++p) {
			const int q = (s.dealer + p) & 3;
			emit(Ev::Deal, q, 0, 0, to_list(s.hand[q]));
		}

	const int left = (s.dealer + 1) & 3;
	s.turn = int8_t(left);
	switch (s.kind) {
		case Kind::Blackbird:
			s.phase = Phase::Bid;
			break;
		case Kind::Spades:
			s.phase = Phase::Bid;
			s.trump = 3;
			break;
		case Kind::Hearts:
			s.give_dir = int8_t((s.hand_no - 1) % 4 == 0 ? 1 : (s.hand_no - 1) % 4 == 1 ? 3 : (s.hand_no - 1) % 4 == 2 ? 2 : 0);
			if (s.give_dir) {
				s.phase = Phase::Give;
				s.turn = 0;
			} else {
				begin_play();
			}
			break;
		case Kind::Euchre:
			s.phase = Phase::Order1;
			s.up_card = int8_t(cards[total - 1]);
			emit(Ev::TurnUp, s.dealer, 0, 0, { s.up_card });
			break;
	}
}

void TrickGame::fix_trump(int suit) {
	s.trump = int8_t(suit);
	emit(Ev::Trump, s.turn, suit, s.alone >= 0 ? 1 : 0);
}

void TrickGame::take_nest(int player) {
	emit(Ev::TakeNest, player, 0, 0, to_list(s.hole));
	s.hand[player] |= s.hole;
	s.hole = 0;
	s.bidder = int8_t(player);
	s.turn = int8_t(player);
	s.phase = Phase::Nest;
}

void TrickGame::begin_play() {
	s.phase = Phase::Play;
	s.trick_no = 0;
	s.trick_count = 0;
	s.best_player = -1;
	int lead = (s.dealer + 1) & 3;
	if (s.kind == Kind::Hearts) {
		for (int p = 0; p < 4; ++p)
			if (s.hand[p] & bit(C2))
				lead = p;
	}
	if (!active(lead))
		lead = next_active(lead);
	s.leader = s.turn = s.first_leader = int8_t(lead);
}

uint64_t TrickGame::legal_plays() const {
	const uint64_t h = s.hand[s.turn];
	if (s.trick_count == 0) {
		if (s.kind == Kind::Hearts) {
			if (s.trick_no == 0 && (h & bit(C2)))
				return bit(C2);
			if (!s.broken) {
				const uint64_t clean = h & ~suit_mask(2);
				return clean ? clean : h;
			}
		} else if (s.kind == Kind::Spades && !s.broken) {
			const uint64_t clean = h & ~suit_mask(3);
			return clean ? clean : h;
		}
		return h;
	}
	const int lead = esuit(s.trick[s.leader]);
	const uint64_t follow = h & suit_mask(lead);
	if (follow) {
		if (s.kind == Kind::Blackbird)
			return follow | (h & bit(BIRD));
		return follow;
	}
	if (s.kind == Kind::Hearts && s.trick_no == 0 && !rules.open_first) {
		const uint64_t clean = h & ~suit_mask(2) & ~bit(QS);
		if (clean)
			return clean;
	}
	return h;
}

bool TrickGame::is_legal(const Move &m) const {
	if (s.phase == Phase::Done)
		return false;
	const uint64_t h = s.hand[s.turn];
	const uint64_t mask = move_mask(m);
	switch (s.phase) {
		case Phase::Bid:
			if (s.kind == Kind::Spades) {
				if (m.type == Mt::BlindNil) {
					const int team = s.turn & 1;
					return rules.blind_nil && s.scores[team ^ 1] - s.scores[team] >= 100;
				}
				return m.type == Mt::Bid && m.a <= 13;
			}
			if (m.type == Mt::Pass)
				return !(s.high_bid == 0 && s.turn == s.dealer);
			return m.type == Mt::Bid && m.a * 5 >= rules.min_bid && m.a * 5 > s.high_bid && m.a * 5 <= rules.max_bid;
		case Phase::Nest:
			return m.type == Mt::Discard && m.n == rules.nest && count(mask) == rules.nest && (mask & ~h) == 0 && !(mask & bit(BIRD));
		case Phase::Name:
			return m.type == Mt::NameSuit && m.a < 4;
		case Phase::Give:
			return m.type == Mt::Give && m.n == 3 && count(mask) == 3 && (mask & ~h) == 0;
		case Phase::Order1:
			return m.type == Mt::Pass || (m.type == Mt::Order && m.a <= 1);
		case Phase::Order2: {
			if (m.type == Mt::Pass)
				return !(rules.stick_dealer && s.turn == s.dealer);
			const int suit = m.a & 15;
			return m.type == Mt::NameSuit && suit < 4 && (m.a >> 4) <= 1 && suit != s.up_card / 13;
		}
		case Phase::DealerDiscard:
			return m.type == Mt::Discard && m.n == 1 && (mask & h);
		case Phase::Play:
			return m.type == Mt::Play && m.n == 1 && (mask & legal_plays());
		case Phase::Done:
			break;
	}
	return false;
}

void TrickGame::apply(const Move &m) {
	const int me = s.turn;
	switch (s.phase) {
		case Phase::Bid:
			if (s.kind == Kind::Spades) {
				s.blind[me] = m.type == Mt::BlindNil;
				s.bid[me] = m.type == Mt::BlindNil ? 0 : m.a;
				emit(Ev::Bid, me, s.bid[me], s.blind[me] ? 1 : 0);
				if (me == s.dealer)
					begin_play();
				else
					s.turn = int8_t((me + 1) & 3);
				return;
			}
			if (m.type == Mt::Pass) {
				s.passed[me] = true;
				s.pass_level[me] = int16_t(std::max<int>(s.high_bid + 5, rules.min_bid));
				emit(Ev::Pass, me);
			} else {
				s.high_bid = s.bid[me] = int16_t(m.a * 5);
				s.bidder = int8_t(me);
				emit(Ev::Bid, me, s.high_bid);
			}
			{
				int in = 0;
				for (int p = 0; p < 4; ++p)
					in += !s.passed[p];
				if (s.bidder >= 0 && (s.high_bid >= rules.max_bid || (in == 1 && !s.passed[s.bidder]))) {
					take_nest(s.bidder);
					return;
				}
				int n = me;
				do
					n = (n + 1) & 3;
				while (s.passed[n]);
				s.turn = int8_t(n);
			}
			return;
		case Phase::Nest: {
			const uint64_t mask = move_mask(m);
			s.hand[me] &= ~mask;
			s.hole = mask;
			emit(Ev::Discard, me, m.n, 0, to_list(mask));
			s.phase = Phase::Name;
			return;
		}
		case Phase::Name:
			fix_trump(m.a);
			begin_play();
			return;
		case Phase::Give:
			s.given[me] = move_mask(m);
			if (me == 3)
				finish_gives();
			else
				s.turn = int8_t(me + 1);
			return;
		case Phase::Order1:
			if (m.type == Mt::Pass) {
				emit(Ev::Pass, me);
				s.passed[me] = true;
				++s.order_calls;
				if (me == s.dealer) {
					s.phase = Phase::Order2;
					emit(Ev::Note, s.dealer, 0, 0, { s.up_card }, "turned_down");
				}
				s.turn = int8_t((me + 1) & 3);
				return;
			}
			s.bidder = int8_t(me);
			s.picked_up = 1;
			if (m.a == 1)
				s.alone = int8_t(me);
			fix_trump(s.up_card / 13);
			if (!active(s.dealer)) {
				begin_play();
				return;
			}
			s.hole &= ~bit(s.up_card);
			s.hand[s.dealer] |= bit(s.up_card);
			emit(Ev::TakeNest, s.dealer, 0, 0, { s.up_card });
			s.turn = s.dealer;
			s.phase = Phase::DealerDiscard;
			return;
		case Phase::Order2:
			if (m.type == Mt::Pass) {
				emit(Ev::Pass, me);
				++s.order_calls;
				if (me == s.dealer) {
					emit(Ev::Note, s.dealer, 0, 0, {}, "redeal");
					s.dealer = int8_t((s.dealer + 1) & 3);
					deal();
					return;
				}
				s.turn = int8_t((me + 1) & 3);
				return;
			}
			s.bidder = int8_t(me);
			if (m.a >> 4)
				s.alone = int8_t(me);
			fix_trump(m.a & 15);
			begin_play();
			return;
		case Phase::DealerDiscard: {
			const uint64_t mask = move_mask(m);
			s.hand[me] &= ~mask;
			s.hole |= mask;
			emit(Ev::Discard, me, 1, 0, to_list(mask));
			begin_play();
			return;
		}
		case Phase::Play:
			play_card(m.c[0]);
			return;
		case Phase::Done:
			return;
	}
}

void TrickGame::finish_gives() {
	for (int p = 0; p < 4; ++p) {
		const int to = (p + s.give_dir) & 3;
		s.hand[p] &= ~s.given[p];
		emit(Ev::Give, p, to, 0, to_list(s.given[p]));
	}
	for (int p = 0; p < 4; ++p)
		s.hand[(p + s.give_dir) & 3] |= s.given[p];
	begin_play();
}

void TrickGame::play_card(int c) {
	const int me = s.turn;
	const uint64_t b = bit(c);
	if (s.trick_count > 0) {
		const int lead = esuit(s.trick[s.leader]);
		if (esuit(c) != lead && !(s.kind == Kind::Blackbird && c == BIRD))
			s.voids[me] |= uint8_t(1 << lead);
	}
	s.hand[me] &= ~b;
	s.played |= b;
	s.trick[me] = int8_t(c);
	s.hist_player[s.hist_n] = int8_t(me);
	s.hist_card[s.hist_n++] = int8_t(c);
	if (s.trick_count == 0 || beats(c, s.trick[s.best_player]))
		s.best_player = int8_t(me);
	++s.trick_count;
	if ((s.kind == Kind::Hearts && c / 13 == 2) || (s.kind == Kind::Spades && c / 13 == 3))
		s.broken = true;
	emit(Ev::Play, me, 0, 0, { c });
	const int size = s.alone >= 0 ? 3 : 4;
	if (s.trick_count == size)
		finish_trick();
	else
		s.turn = int8_t(next_active(me));
}

void TrickGame::finish_trick() {
	const int w = s.best_player;
	int pts = 0;
	for (int p = 0; p < 4; ++p)
		if (s.trick[p] >= 0) {
			pts += t->points[s.trick[p]];
			if (rules.jack_diamonds && s.kind == Kind::Hearts && s.trick[p] == JD)
				s.hand_scores[w] -= 10;
		}
	++s.tricks[w];
	++s.trick_no;
	s.last_winner = int8_t(w);
	const bool last = s.trick_no == s.hand_size;
	if (last && s.kind == Kind::Blackbird) {
		each(s.hole, [&](int c) { pts += t->points[c]; });
	}
	s.points[w] = int16_t(s.points[w] + pts);
	if (log) {
		std::vector<int> cards;
		for (int i = 0, p = s.leader; i < 4; ++i, p = (p + 1) & 3)
			if (s.trick[p] >= 0)
				cards.push_back(s.trick[p]);
		emit(Ev::Trick, w, pts, last ? 1 : 0, cards);
	}
	for (int8_t &c : s.trick)
		c = -1;
	s.trick_count = 0;
	s.best_player = -1;
	s.leader = s.turn = int8_t(w);
	if (last)
		finish_hand();
}

void TrickGame::set_scores(int team, int delta) {
	s.hand_scores[team] = s.hand_scores[team + 2] = delta;
	s.scores[team] += delta;
	s.scores[team + 2] = s.scores[team];
}

void TrickGame::finish_hand() {
	s.phase = Phase::Done;
	int over = -1;
	switch (s.kind) {
		case Kind::Blackbird: {
			const int bt = s.bidder & 1;
			for (int team = 0; team < 2; ++team) {
				const int got = s.points[team] + s.points[team + 2];
				set_scores(team, team == bt && got < s.high_bid ? -s.high_bid : got);
			}
			if ((s.scores[0] >= rules.target || s.scores[1] >= rules.target) && s.scores[0] != s.scores[1])
				over = s.scores[0] > s.scores[1] ? 0 : 1;
			break;
		}
		case Kind::Spades: {
			for (int team = 0; team < 2; ++team) {
				int delta = 0;
				int contract = 0;
				int taken = 0;
				int loose = 0;
				for (int p = team; p < 4; p += 2) {
					if (s.bid[p] == 0) {
						const int worth = s.blind[p] ? 200 : 100;
						delta += s.tricks[p] == 0 ? worth : -worth;
						loose += s.tricks[p];
					} else {
						contract += s.bid[p];
						taken += s.tricks[p];
					}
				}
				int over_tricks = loose;
				if (contract > 0) {
					if (taken >= contract) {
						delta += contract * 10;
						over_tricks += taken - contract;
					} else {
						delta -= contract * 10;
					}
				}
				if (rules.bags) {
					delta += over_tricks;
					int bags = s.bags[team] + over_tricks;
					while (bags >= 10) {
						bags -= 10;
						delta -= 100;
					}
					s.bags[team] = s.bags[team + 2] = bags;
				}
				set_scores(team, delta);
			}
			if ((s.scores[0] >= rules.target || s.scores[1] >= rules.target) && s.scores[0] != s.scores[1])
				over = s.scores[0] > s.scores[1] ? 0 : 1;
			break;
		}
		case Kind::Hearts: {
			int shooter = -1;
			for (int p = 0; p < 4; ++p)
				if (s.points[p] == 26)
					shooter = p;
			for (int p = 0; p < 4; ++p) {
				if (shooter < 0)
					s.hand_scores[p] += s.points[p];
				else if (rules.moon == 1)
					s.hand_scores[p] += p == shooter ? -26 : 0;
				else
					s.hand_scores[p] += p == shooter ? 0 : 26;
				s.scores[p] += s.hand_scores[p];
			}
			int low = s.scores[0];
			int high = s.scores[0];
			for (int p = 1; p < 4; ++p) {
				low = std::min(low, s.scores[p]);
				high = std::max(high, s.scores[p]);
			}
			if (high >= rules.target) {
				int lows = 0;
				int who = 0;
				for (int p = 0; p < 4; ++p)
					if (s.scores[p] == low) {
						++lows;
						who = p;
					}
				if (lows == 1)
					over = who;
			}
			if (shooter >= 0)
				emit(Ev::Note, shooter, 0, 0, {}, "moon");
			break;
		}
		case Kind::Euchre: {
			const int makers = s.bidder & 1;
			const int took = s.tricks[makers] + s.tricks[makers + 2];
			const int points = took == 5 ? (s.alone >= 0 ? 4 : 2) : took >= 3 ? 1 : 2;
			const int side = took >= 3 ? makers : makers ^ 1;
			set_scores(side ^ 1, 0);
			set_scores(side, points);
			if (s.scores[side] >= rules.target)
				over = side;
			break;
		}
	}
	s.match_done = over >= 0;
	emit(Ev::HandEnd, over, s.bidder);
	if (s.match_done)
		emit(Ev::MatchEnd, over);
}

double TrickGame::spades_tricks(uint64_t h) const {
	const uint64_t trumps = h & suit_mask(3);
	const int len = count(trumps);
	double est = 0;
	each(trumps, [&](int c) {
		const int up = count(higher(c) & ~h);
		if (up == 0)
			est += 1.0;
		else if (up == 1)
			est += len >= 2 ? 0.85 : 0.45;
		else if (up == 2)
			est += len >= 3 ? 0.7 : 0.25;
		else if (up == 3 && len >= 4)
			est += 0.55;
	});
	if (len > 4)
		est += (len - 4) * 0.55;
	int small = std::max(0, len - 1);
	for (int suit = 0; suit < 3; ++suit) {
		const uint64_t m = h & suit_mask(suit);
		const int n = count(m);
		const int base = suit * 13;
		if (m & bit(base + 12))
			est += n > 6 ? 0.7 : 0.93;
		if (m & bit(base + 11))
			est += n == 1 ? 0.25 : (m & bit(base + 12)) ? 0.8 : n > 5 ? 0.45 : 0.62;
		if ((m & bit(base + 10)) && n >= 3 && n <= 5)
			est += (m & (bit(base + 12) | bit(base + 11))) ? 0.35 : 0.2;
		if (n <= 1 && small > 0) {
			const double ruffs = n == 0 ? std::min(2, small) * 0.6 : 0.4;
			est += len <= 3 ? ruffs : ruffs * 0.6;
			small -= n == 0 ? 2 : 1;
		}
	}
	return est;
}

double TrickGame::nil_risk(uint64_t h) const {
	double risk = 0;
	const uint64_t trumps = h & suit_mask(3);
	each(trumps, [&](int c) {
		const int r = crank(c);
		risk += r >= 13 ? 4.0 : r == 12 ? 1.4 : r == 11 ? 0.8 : r == 10 ? 0.45 : 0.12;
	});
	if (count(trumps) > 3)
		risk += (count(trumps) - 3) * 0.7;
	for (int suit = 0; suit < 3; ++suit) {
		const uint64_t m = h & suit_mask(suit);
		const int n = count(m);
		int low = 0;
		each(m, [&](int c) { low += crank(c) <= 7; });
		each(m, [&](int c) {
			const int r = crank(c);
			if (r >= 10)
				risk += (r - 9) * 0.16 * (low >= 3 ? 0.35 : low == 2 ? 0.7 : n == 1 ? 0.9 : 1.2);
		});
	}
	return risk;
}

double TrickGame::blackbird_points(uint64_t h, int *suit_out) const {
	double best = -1;
	for (int suit = 0; suit < 4; ++suit) {
		const int k = suit + 1;
		const uint64_t trumps = h & t->mask[k][suit];
		const int len = count(trumps);
		double v = (rules.ruleset == 0 ? 26 : 44) + len * 6.5;
		each(trumps, [&](int c) {
			const int up = count(t->higher[k][c] & ~h);
			if (c == BIRD)
				v += 17;
			else
				v += up == 0 ? 11 : up == 1 ? 7 : up == 2 ? 3.5 : 0;
		});
		for (int o = 0; o < 4; ++o) {
			if (o == suit)
				continue;
			const uint64_t m = h & t->mask[k][o] & ~bit(BIRD);
			const int n = count(m);
			each(m, [&](int c) {
				const int up = count(t->higher[k][c] & ~h);
				if (up == 0)
					v += n <= 3 ? 10 : 6;
				else if (up == 1 && n >= 2)
					v += 3;
			});
			if (n <= 1 && len >= 3)
				v += n == 0 ? 7 : 4;
		}
		if (v > best) {
			best = v;
			if (suit_out)
				*suit_out = suit;
		}
	}
	return std::min<double>(best, rules.max_bid);
}

double TrickGame::euchre_strength(uint64_t h, int trump) const {
	const int k = trump + 1;
	double v = 0;
	const uint64_t trumps = h & t->mask[k][trump];
	each(trumps, [&](int c) {
		const int r = t->rank[k][c];
		v += r == 17 ? 3.1 : r == 16 ? 2.5 : r == 14 ? 1.9 : r == 13 ? 1.5 : r == 12 ? 1.2 : 1.0;
	});
	int voids = 0;
	for (int o = 0; o < 4; ++o) {
		if (o == trump)
			continue;
		const uint64_t m = h & t->mask[k][o];
		if (!m) {
			++voids;
			continue;
		}
		if (m & bit(o * 13 + 12))
			v += count(m) == 1 ? 1.1 : 0.9;
		else if ((m & bit(o * 13 + 11)) && count(m) == 1)
			v += 0.25;
	}
	if (trumps)
		v += voids * 0.45;
	return v;
}

float TrickGame::give_value(uint64_t h, int c) const {
	const int suit = c / 13;
	const int r = c % 13 + 2;
	const uint64_t m = h & suit_mask(suit);
	const int n = count(m);
	if (suit == 3) {
		const int below = count(m & (bit(QS) - 1));
		if (c == QS)
			return below >= 4 ? 1.0f : 16.0f - below * 2.0f;
		if (c > QS)
			return below >= 4 ? 2.0f : 13.0f - below * 1.5f;
		return -4.0f + (n <= 1 ? 2.0f : 0.0f);
	}
	float v = float(r) * 0.75f;
	if (suit == 2)
		v += r >= 11 ? 3.0f : r >= 8 ? 1.0f : -2.0f;
	if (n <= 3)
		v += (4 - n) * 1.6f;
	int low = 0;
	each(m, [&](int o) { low += o % 13 + 2 <= 6; });
	v -= std::min(low, 3) * 0.9f;
	if (suit == 0 && r == 14)
		v -= 1.0f;
	return v;
}

float TrickGame::nest_keep(uint64_t h, int c, int trump) const {
	const int k = trump + 1;
	if (c == BIRD)
		return 100;
	const int suit = t->esuit[k][c];
	const int r = t->rank[k][c];
	const int up = count(t->higher[k][c] & ~h);
	if (suit == trump)
		return 40.0f + r;
	const int n = count(h & t->mask[k][suit] & ~bit(BIRD));
	float v = up == 0 ? 26.0f : up == 1 ? 9.0f : 0.0f;
	v += float(n) * 1.3f + float(r) * 0.1f;
	if (t->points[c] && up > 0)
		v -= 1.5f;
	return v;
}

void TrickGame::give_candidates(std::vector<Move> &out) const {
	const uint64_t h = s.hand[s.turn];
	std::pair<float, int> order[16];
	int n = 0;
	each(h, [&](int c) { order[n++] = { -give_value(h, c), c }; });
	std::sort(order, order + n);
	const int top = std::min(n, 7);
	for (int a = 0; a < top; ++a)
		for (int b = a + 1; b < top; ++b)
			for (int c = b + 1; c < top; ++c)
				if (a + b + c <= 9)
					out.push_back(multi(Mt::Give, bit(order[a].second) | bit(order[b].second) | bit(order[c].second)));
}

void TrickGame::nest_candidates(std::vector<Move> &out) const {
	const uint64_t h = s.hand[s.turn];
	std::pair<double, int> suits[4];
	for (int suit = 0; suit < 4; ++suit) {
		double v = 0;
		each(h & t->mask[suit + 1][suit], [&](int c) { v += 10 + t->rank[suit + 1][c]; });
		suits[suit] = { -v, suit };
	}
	std::sort(suits, suits + 4);
	for (int i = 0; i < 2; ++i) {
		const int trump = suits[i].second;
		std::pair<float, int> order[32];
		int n = 0;
		each(h & ~bit(BIRD), [&](int c) { order[n++] = { nest_keep(h, c, trump), c }; });
		std::sort(order, order + n);
		uint64_t base = 0;
		for (int j = 0; j < rules.nest; ++j)
			base |= bit(order[j].second);
		auto push = [&](uint64_t m) {
			const Move mv = multi(Mt::Discard, m);
			if (std::find(out.begin(), out.end(), mv) == out.end())
				out.push_back(mv);
		};
		push(base);
		for (int a = rules.nest - 1; a >= rules.nest - 3; --a)
			for (int b = rules.nest; b < std::min(n, rules.nest + 3); ++b)
				push((base & ~bit(order[a].second)) | bit(order[b].second));
	}
}

void TrickGame::candidates(std::vector<Move> &out) const {
	out.clear();
	if (s.phase == Phase::Done)
		return;
	const uint64_t h = s.hand[s.turn];
	switch (s.phase) {
		case Phase::Bid:
			if (s.kind == Kind::Spades) {
				const int est = int(std::lround(spades_tricks(h)));
				for (int b = std::max(1, est - 2); b <= std::min(13, est + 2); ++b)
					out.push_back(Move::of(Mt::Bid, b));
				if (nil_risk(h) < 3.2)
					out.push_back(Move::of(Mt::Bid, 0));
				return;
			}
			if (!(s.high_bid == 0 && s.turn == s.dealer))
				out.push_back(Move::of(Mt::Pass));
			{
				const int low = std::max<int>(s.high_bid + 5, rules.min_bid);
				const double est = blackbird_points(h);
				for (int b = low; b <= rules.max_bid && b < low + 25; b += 5)
					if (b == low || b <= est + 15)
						out.push_back(Move::of(Mt::Bid, b / 5));
			}
			return;
		case Phase::Nest:
			nest_candidates(out);
			return;
		case Phase::Name:
			for (int i = 0; i < 4; ++i)
				if (h & t->mask[0][i])
					out.push_back(Move::of(Mt::NameSuit, i));
			return;
		case Phase::Give:
			give_candidates(out);
			return;
		case Phase::Order1:
			out.push_back(Move::of(Mt::Pass));
			out.push_back(Move::of(Mt::Order, 0));
			if (euchre_strength(h, s.up_card / 13) > 6.0)
				out.push_back(Move::of(Mt::Order, 1));
			return;
		case Phase::Order2:
			if (!(rules.stick_dealer && s.turn == s.dealer))
				out.push_back(Move::of(Mt::Pass));
			for (int i = 0; i < 4; ++i)
				if (i != s.up_card / 13) {
					out.push_back(Move::of(Mt::NameSuit, i));
					if (euchre_strength(h, i) > 6.0)
						out.push_back(Move::of(Mt::NameSuit, i | 16));
				}
			return;
		case Phase::DealerDiscard:
			each(h, [&](int c) { out.push_back(Move::card(Mt::Discard, c)); });
			return;
		case Phase::Play:
			each(legal_plays(), [&](int c) { out.push_back(Move::card(Mt::Play, c)); });
			return;
		case Phase::Done:
			return;
	}
}

TrickGame::Context TrickGame::context(int me) const {
	Context x;
	x.me = me;
	x.partner = (me + 2) & 3;
	x.hand = s.hand[me];
	x.legal = legal_plays();
	x.unseen = t->deck & ~s.played & ~x.hand;
	if (s.kind == Kind::Blackbird && me == s.bidder)
		x.unseen &= ~s.hole;
	x.left = s.hand_size - s.trick_no;
	if (s.trick_count) {
		x.lead = esuit(s.trick[s.leader]);
		x.best = s.trick[s.best_player];
		x.partner_best = s.best_player == x.partner;
		for (int p = 0; p < 4; ++p)
			if (s.trick[p] >= 0)
				x.table_points += t->points[s.trick[p]];
	}
	const int size = s.alone >= 0 ? 3 : 4;
	int p = me;
	for (int i = s.trick_count + 1; i < size; ++i) {
		p = next_active(p);
		x.after_mask |= uint8_t(1 << p);
		++x.after;
		if (s.kind == Kind::Hearts || p != x.partner)
			++x.opp_after;
	}
	return x;
}

float TrickGame::hold_chance(const Context &x, int c) const {
	if (x.opp_after == 0)
		return 1.0f;
	const int suit = esuit(c);
	const int lead = x.lead < 0 ? suit : x.lead;
	const int over = count(higher(c) & x.unseen);
	float p = 1.0f;
	const int unseen_suit = count(suit_mask(lead) & x.unseen);
	for (int q = 0; q < 4; ++q) {
		if (!(x.after_mask & (1 << q)) || (s.kind != Kind::Hearts && q == x.partner))
			continue;
		const bool empty = s.voids[q] & (1 << suit);
		if (!empty && over > 0)
			p *= std::pow(0.68f, float(std::min(over, 5)));
		if (s.trump >= 0 && suit != s.trump) {
			if (s.voids[q] & (1 << lead))
				p *= (s.voids[q] & (1 << s.trump)) ? 1.0f : 0.35f;
			else if (unseen_suit <= 4)
				p *= 0.55f + unseen_suit * 0.1f;
		}
	}
	return p;
}

void TrickGame::spades_logits(const Context &x, const int *cards, int n, float *out, const Profile &) const {
	const int me = x.me;
	const int team = me & 1;
	int need = 0;
	int opp_need = 0;
	for (int p = 0; p < 4; ++p) {
		const int b = std::max<int>(s.bid[p], 0);
		if ((p & 1) == team)
			need += b - (s.bid[p] == 0 ? 0 : s.tricks[p]);
		else
			opp_need += b - (s.bid[p] == 0 ? 0 : s.tricks[p]);
	}
	const bool nil = s.bid[me] == 0 && s.tricks[me] == 0;
	const bool partner_nil = s.bid[x.partner] == 0 && s.tricks[x.partner] == 0;
	float want = need > 0 ? 1.0f + std::min(0.8f, float(need) / float(std::max(1, x.left))) : -0.45f;
	if (need <= 0 && opp_need > 0 && opp_need >= x.left - 1)
		want = 1.1f;
	if (!rules.bags && need <= 0)
		want = 0.3f;
	const bool opp_nil_best = x.best >= 0 && !x.partner_best && s.bid[s.best_player] == 0 && s.tricks[s.best_player] == 0;
	for (int i = 0; i < n; ++i) {
		const int c = cards[i];
		const int suit = esuit(c);
		const float r = float(crank(c));
		const bool wins = x.best < 0 || beats(c, x.best);
		const float hold = wins ? hold_chance(x, c) : 0.0f;
		float v = 0;
		if (nil) {
			v = wins ? -7.0f * hold - r * 0.06f : 1.0f + r * 0.22f + (suit == 3 ? 1.5f : 0.0f);
			if (x.lead < 0)
				v = -r * 0.45f - (suit == 3 ? 1.0f : 0.0f);
			out[i] = v;
			continue;
		}
		if (partner_nil) {
			if (x.lead < 0)
				v = r * 0.28f;
			else if (x.partner_best)
				v = wins ? 5.0f * hold : -r * 0.05f;
			else if (x.after_mask & (1 << x.partner))
				v = wins ? 1.5f * hold + r * 0.15f : -r * 0.05f;
			else
				v = wins ? want * 1.8f * hold - r * 0.07f : -r * 0.08f;
			out[i] = v;
			continue;
		}
		if (opp_nil_best) {
			out[i] = wins ? -2.5f - r * 0.05f : r * 0.08f;
			continue;
		}
		if (x.lead < 0) {
			v = want * 2.6f * hold;
			if (want > 0) {
				v -= (1.0f - hold) * r * 0.13f;
				if (suit == 3)
					v -= x.left > 6 ? 1.0f : 0.2f;
				else
					v += count(x.hand & suit_mask(suit)) <= 2 ? 0.35f : 0.0f;
				if (suit != 3 && (s.voids[x.partner] & (1 << suit)))
					v += 1.0f;
			} else {
				v -= r * 0.06f;
			}
		} else if (x.partner_best) {
			const float safe = hold_chance(x, x.best);
			v = wins ? want * 1.6f * (hold - safe) - 0.5f - r * 0.05f : -r * (want > 0 ? 0.13f : -0.08f);
			if (suit == 3 && x.lead != 3)
				v -= 0.9f;
		} else if (wins) {
			v = want * 2.8f * hold - r * 0.10f;
			if (suit == 3 && x.lead != 3)
				v += want > 0 ? 0.2f : -0.8f;
		} else {
			v = want > 0 ? -r * 0.15f : r * 0.10f;
			if (suit == 3)
				v -= want > 0 ? 0.8f : -0.4f;
			if (suit != x.lead && count(x.hand & suit_mask(suit)) == 1 && (x.hand & suit_mask(3)))
				v += 0.4f;
		}
		out[i] = v;
	}
}

void TrickGame::hearts_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const {
	int holder = -1;
	int holders = 0;
	int total = 0;
	for (int p = 0; p < 4; ++p)
		if (s.points[p] > 0) {
			holder = p;
			++holders;
			total += s.points[p];
		}
	const bool queen_out = x.unseen & bit(QS);
	const bool have_queen = x.hand & bit(QS);
	bool shooting = false;
	if ((holders == 0 || (holders == 1 && holder == x.me)) && x.left >= 3) {
		int tops = 0;
		each(x.hand, [&](int c) { tops += (higher(c) & x.unseen) == 0; });
		shooting = tops * 1.35f + float(who.aggression) >= float(x.left) * 0.8f && (total > 3 || tops >= x.left - 2);
	}
	const bool stop_moon = holders == 1 && holder != x.me && total >= 12;
	for (int i = 0; i < n; ++i) {
		const int c = cards[i];
		const int suit = c / 13;
		const float r = float(c % 13 + 2);
		const bool wins = x.best < 0 || beats(c, x.best);
		const float hold = wins ? hold_chance(x, c) : 0.0f;
		float v = 0;
		if (shooting) {
			out[i] = wins ? 3.0f * hold + (x.table_points ? 1.0f : 0.0f) - r * 0.02f : -float(t->points[c]) * 2.0f - r * 0.1f;
			continue;
		}
		if (x.lead < 0) {
			v = -hold * (suit == 2 ? 3.2f : 1.3f) - r * 0.07f;
			if (suit == 3) {
				if (c == QS)
					v -= 6.0f;
				else if (c > QS)
					v -= queen_out ? 4.0f : 0.5f;
				else if (queen_out && !(x.hand & (bit(KS) | bit(AS))))
					v += 1.6f;
				else if (have_queen)
					v -= 1.2f;
			}
			const int out_there = count(suit_mask(suit) & x.unseen);
			if (out_there == 0)
				v -= 3.0f;
			else if (x.left > 9 && suit != 2)
				v += 0.4f + (count(x.hand & suit_mask(suit)) <= 2 ? 0.6f : 0.0f);
		} else if (suit != x.lead) {
			if (c == QS)
				v = 9.0f;
			else if (suit == 3 && c > QS && (queen_out || have_queen))
				v = 5.0f + r * 0.1f;
			else if (suit == 2)
				v = 2.2f + r * 0.24f;
			else
				v = r * 0.22f + (count(x.hand & suit_mask(suit)) <= 2 ? 0.8f : 0.0f) - (higher(c) & x.unseen ? 0.0f : -0.8f);
			if (stop_moon && holder == s.best_player && t->points[c])
				v -= 5.0f;
		} else {
			float risk = float(x.table_points);
			if (x.after > 0)
				risk += float(x.after) * (suit == 2 ? 0.9f : 0.35f + 0.05f * float(13 - x.left));
			if (suit == 3 && queen_out && x.after > 0)
				risk += 4.5f;
			if (c == QS)
				risk += 13.0f;
			if (stop_moon && risk > 0 && risk < 8 && holder == s.best_player)
				risk = -4.0f;
			if (wins) {
				v = -risk * 0.75f * hold;
				v += risk < 1.0f ? r * 0.16f : (x.after == 0 ? r * 0.10f : -r * 0.10f);
			} else {
				v = 0.8f + r * 0.18f;
				if (c == QS)
					v += 7.0f;
			}
		}
		out[i] = v;
	}
}

void TrickGame::euchre_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const {
	const bool maker = (s.bidder & 1) == (x.me & 1);
	const int trumps_out = count(suit_mask(s.trump) & x.unseen);
	for (int i = 0; i < n; ++i) {
		const int c = cards[i];
		const int suit = esuit(c);
		const bool trump = suit == s.trump;
		const float r = float(crank(c));
		const bool wins = x.best < 0 || beats(c, x.best);
		const float hold = wins ? hold_chance(x, c) : 0.0f;
		float v = 0;
		if (x.lead < 0) {
			v = 2.4f * hold - (1.0f - hold) * r * 0.05f;
			if (trump) {
				if (maker)
					v += (x.me == s.bidder ? 1.3f : 1.0f) * (0.6f + float(who.trump_lead)) * (trumps_out > 0 ? 1.0f : -0.6f);
				else
					v -= 1.8f;
			} else if (count(x.hand & suit_mask(suit)) == 1) {
				v += 0.5f;
			}
		} else if (x.partner_best && s.alone < 0) {
			const float safe = hold_chance(x, x.best);
			v = wins ? 2.2f * (hold - safe) - 0.7f - r * 0.05f : -r * 0.10f;
			if (trump && x.lead != s.trump)
				v -= 1.2f;
		} else if (wins) {
			v = 3.0f * hold - r * 0.09f;
		} else {
			v = -r * 0.13f - (trump ? 1.4f : 0.0f);
			if (!trump && suit != x.lead && count(x.hand & suit_mask(suit)) == 1 && (x.hand & suit_mask(s.trump)))
				v += 0.6f;
		}
		out[i] = v;
	}
}

void TrickGame::blackbird_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const {
	const bool attack = (s.bidder & 1) == (x.me & 1);
	const bool final_trick = x.left <= 1;
	const int trumps_out = count(suit_mask(s.trump) & x.unseen);
	const float partner_hold = x.partner_best ? hold_chance(x, x.best) : 0.0f;
	const float pot = float(x.table_points) + float(x.after) * 2.5f + (final_trick ? 12.0f : 1.5f);
	for (int i = 0; i < n; ++i) {
		const int c = cards[i];
		const int suit = esuit(c);
		const bool trump = suit == s.trump;
		const float r = float(crank(c));
		const float pts = float(t->points[c]);
		const bool wins = x.best < 0 || beats(c, x.best);
		const float hold = wins ? hold_chance(x, c) : 0.0f;
		float v = 0;
		if (x.lead < 0) {
			v = (hold - 0.45f) * (3.0f + pts * 0.14f);
			if (hold < 0.6f)
				v -= pts * 0.22f + r * 0.03f;
			if (trump) {
				if (attack)
					v += trumps_out > 0 ? 0.5f + float(who.trump_lead) : -1.0f;
				else
					v -= 0.9f;
				if (c == BIRD && trumps_out > 4)
					v += attack ? 0.4f : -0.4f;
			}
			if (!trump && (s.voids[x.partner] & (1 << suit)))
				v += 0.8f;
		} else if (x.partner_best) {
			const float stay = partner_hold;
			if (wins)
				v = pot * 0.13f * (hold - stay) - 0.6f - r * 0.03f + pts * 0.05f;
			else
				v = pts * 0.24f * (stay - 0.42f) * 2.0f - (pts > 0 ? 0.0f : r * 0.04f);
			if (trump && x.lead != s.trump)
				v -= 1.0f;
			if (c == BIRD && hold > 0.9f)
				v -= 1.2f;
		} else if (wins) {
			v = pot * 0.19f * hold + 0.9f * hold + pts * 0.2f * (hold - 0.5f) - r * 0.035f;
			if (trump && x.lead != s.trump)
				v -= pot < 7 ? 0.9f : 0.0f;
			if (c == BIRD)
				v -= pot < 14 ? 1.8f : 0.2f;
		} else {
			const bool rescue = x.after_mask & (1 << x.partner);
			v = -pts * (rescue ? 0.12f : 0.26f) - r * 0.05f - (trump ? 1.0f : 0.0f);
			if (!trump && suit != x.lead && count(x.hand & suit_mask(suit)) == 1 && (x.hand & suit_mask(s.trump)))
				v += 0.4f;
		}
		out[i] = v;
	}
}

void TrickGame::play_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const {
	switch (s.kind) {
		case Kind::Blackbird:
			blackbird_logits(x, cards, n, out, who);
			break;
		case Kind::Spades:
			spades_logits(x, cards, n, out, who);
			break;
		case Kind::Hearts:
			hearts_logits(x, cards, n, out, who);
			break;
		case Kind::Euchre:
			euchre_logits(x, cards, n, out, who);
			break;
	}
}

void TrickGame::priors(const std::vector<Move> &moves, std::vector<float> &logits, const Profile &who) const {
	logits.assign(moves.size(), 0.0f);
	const uint64_t h = s.hand[s.turn];
	const float bold = float(who.aggression);
	switch (s.phase) {
		case Phase::Bid:
			if (s.kind == Kind::Spades) {
				const double est = spades_tricks(h) + bold * 0.4;
				const double risk = nil_risk(h);
				for (size_t i = 0; i < moves.size(); ++i)
					logits[i] = moves[i].a == 0 ? float(1.4 - risk * 1.2) : float(-(moves[i].a - est) * (moves[i].a - est) * 0.8);
			} else {
				const double est = blackbird_points(h) + bold * 8;
				for (size_t i = 0; i < moves.size(); ++i) {
					if (moves[i].type == Mt::Pass) {
						const int level = std::max<int>(s.high_bid + 5, rules.min_bid);
						logits[i] = float((level - est) * 0.09);
					} else {
						const int b = moves[i].a * 5;
						logits[i] = float((est - b) * 0.05 - (b - s.high_bid) * 0.02);
					}
				}
			}
			break;
		case Phase::Nest:
			for (size_t i = 0; i < moves.size(); ++i)
				logits[i] = -float(i) * 0.12f;
			break;
		case Phase::Name:
			for (size_t i = 0; i < moves.size(); ++i) {
				const int suit = moves[i].a;
				float v = 0;
				each(h & t->mask[suit + 1][suit], [&](int c) { v += 1.0f + float(t->rank[suit + 1][c]) * 0.05f; });
				logits[i] = v;
			}
			break;
		case Phase::Give:
			for (size_t i = 0; i < moves.size(); ++i)
				for (int j = 0; j < moves[i].n; ++j)
					logits[i] += give_value(h, moves[i].c[j]) * 0.22f;
			break;
		case Phase::Order1:
		case Phase::Order2:
			for (size_t i = 0; i < moves.size(); ++i) {
				const Move &m = moves[i];
				if (m.type == Mt::Pass)
					continue;
				const bool first = m.type == Mt::Order;
				const int suit = first ? s.up_card / 13 : m.a & 15;
				double v = euchre_strength(h, suit);
				if (first)
					v += s.turn == s.dealer ? 1.0 : ((s.turn ^ s.dealer) & 1) ? -1.0 : 0.5;
				const bool lone = first ? m.a == 1 : m.a >> 4;
				logits[i] = float(lone ? (v - 8.6) * 0.9 : (v - (first ? 5.4 : 4.9)) * 0.9) + bold * 0.4f;
			}
			break;
		case Phase::DealerDiscard:
			for (size_t i = 0; i < moves.size(); ++i) {
				const int c = moves[i].c[0];
				const int suit = esuit(c);
				logits[i] = -(float(crank(c)) * 0.25f + (suit == s.trump ? 5.0f : 0.0f) - (count(h & suit_mask(suit)) == 1 && crank(c) < 14 ? 1.5f : 0.0f));
			}
			break;
		case Phase::Play: {
			int cards[16];
			float v[16];
			const int n = int(std::min<size_t>(moves.size(), 16));
			for (int i = 0; i < n; ++i)
				cards[i] = moves[size_t(i)].c[0];
			play_logits(context(s.turn), cards, n, v, who);
			for (int i = 0; i < n; ++i)
				logits[size_t(i)] = v[i];
			break;
		}
		case Phase::Done:
			break;
	}
}

Move TrickGame::rollout_move(Rng &rng, const Profile &who) const {
	const uint64_t h = s.hand[s.turn];
	switch (s.phase) {
		case Phase::Bid: {
			if (s.kind == Kind::Spades) {
				const double risk = nil_risk(h);
				if (risk < 1.1 + who.aggression * 0.3 && rng.unit() < 0.85)
					return Move::of(Mt::Bid, 0);
				const double est = spades_tricks(h) + who.bid_bias * who.confidence() + (rng.unit() - 0.5) * 0.9;
				return Move::of(Mt::Bid, std::clamp(int(std::lround(est - 0.15)), 1, 13));
			}
			const double est = blackbird_points(h) + who.bid_bias * who.confidence() + (rng.unit() - 0.5) * 14 + who.aggression * 6;
			const int low = std::max<int>(s.high_bid + 5, rules.min_bid);
			const bool forced = s.high_bid == 0 && s.turn == s.dealer;
			if (forced || (est >= low && low <= rules.max_bid))
				return Move::of(Mt::Bid, low / 5);
			return Move::of(Mt::Pass);
		}
		case Phase::Nest: {
			int trump = 0;
			blackbird_points(h, &trump);
			uint64_t left = h & ~bit(BIRD);
			uint64_t out = 0;
			for (int i = 0; i < rules.nest; ++i) {
				int pick = first(left);
				float low = 1e9f;
				each(left, [&](int c) {
					const float v = nest_keep(h, c, trump);
					if (v < low) {
						low = v;
						pick = c;
					}
				});
				out |= bit(pick);
				left &= ~bit(pick);
			}
			return multi(Mt::Discard, out);
		}
		case Phase::Name: {
			int best = 0;
			float top = -1;
			for (int suit = 0; suit < 4; ++suit) {
				float v = 0;
				each(h & t->mask[suit + 1][suit], [&](int c) { v += 1.0f + float(t->rank[suit + 1][c]) * 0.05f; });
				if (v > top) {
					top = v;
					best = suit;
				}
			}
			return Move::of(Mt::NameSuit, best);
		}
		case Phase::Give: {
			uint64_t left = h;
			uint64_t out = 0;
			for (int i = 0; i < 3; ++i) {
				int pick = first(left);
				float top = -1e9f;
				each(left, [&](int c) {
					const float v = give_value(h, c) + float(rng.unit()) * 1.2f;
					if (v > top) {
						top = v;
						pick = c;
					}
				});
				out |= bit(pick);
				left &= ~bit(pick);
			}
			return multi(Mt::Give, out);
		}
		case Phase::Order1: {
			double v = euchre_strength(h, s.up_card / 13) + who.aggression * 0.5 + (rng.unit() - 0.5) * 0.8;
			v += s.turn == s.dealer ? 1.0 : ((s.turn ^ s.dealer) & 1) ? -1.0 : 0.5;
			if (v > 8.8)
				return Move::of(Mt::Order, 1);
			return v > 5.3 ? Move::of(Mt::Order, 0) : Move::of(Mt::Pass);
		}
		case Phase::Order2: {
			double top = -1;
			int best = 0;
			for (int i = 0; i < 4; ++i)
				if (i != s.up_card / 13) {
					const double v = euchre_strength(h, i) + (3 - i == s.up_card / 13 ? 0.35 : 0.0);
					if (v > top) {
						top = v;
						best = i;
					}
				}
			top += who.aggression * 0.5 + (rng.unit() - 0.5) * 0.8;
			if (top > 8.8)
				return Move::of(Mt::NameSuit, best | 16);
			if (top > 4.8 || (rules.stick_dealer && s.turn == s.dealer))
				return Move::of(Mt::NameSuit, best);
			return Move::of(Mt::Pass);
		}
		case Phase::DealerDiscard: {
			int pick = first(h);
			float low = 1e9f;
			each(h, [&](int c) {
				const int suit = esuit(c);
				const float v = float(crank(c)) * 0.25f + (suit == s.trump ? 5.0f : 0.0f) - (count(h & suit_mask(suit)) == 1 && crank(c) < 14 ? 1.5f : 0.0f);
				if (v < low) {
					low = v;
					pick = c;
				}
			});
			return Move::card(Mt::Discard, pick);
		}
		case Phase::Play: {
			const uint64_t legal = legal_plays();
			if ((legal & (legal - 1)) == 0)
				return Move::card(Mt::Play, first(legal));
			const Context x = context(s.turn);
			int cards[16];
			float v[16];
			int n = 0;
			each(legal, [&](int c) { cards[n++] = c; });
			play_logits(x, cards, n, v, who);
			const float heat = 0.3f * float(std::clamp(who.temperature, 0.4, 2.5));
			int best = 0;
			float top = -1e9f;
			for (int i = 0; i < n; ++i) {
				const float g = v[i] + heat * gumbel(rng);
				if (g > top) {
					top = g;
					best = i;
				}
			}
			return Move::card(Mt::Play, cards[best]);
		}
		case Phase::Done:
			break;
	}
	return Move();
}

void TrickGame::determinize(int o, Rng &rng) {
	const uint64_t own = o >= 0 ? s.hand[o] : 0;
	uint64_t hole_known = 0;
	if (s.kind == Kind::Blackbird && o == s.bidder && (s.phase == Phase::Name || s.phase == Phase::Play))
		hole_known = s.hole;
	if (s.kind == Kind::Euchre) {
		if (!s.picked_up || !active(s.dealer))
			hole_known = bit(s.up_card);
		else if (o == s.dealer && s.phase == Phase::Play)
			hole_known = s.hole & ~own;
	}
	uint64_t fixed[5] = {};
	fixed[4] = hole_known & s.hole;
	if (s.kind == Kind::Euchre && s.picked_up && active(s.dealer) && o != s.dealer && !(s.played & bit(s.up_card)) && s.hand[s.dealer])
		if (!(s.voids[s.dealer] & (1 << s.trump)))
			fixed[s.dealer] |= bit(s.up_card);
	if (o >= 0 && s.kind == Kind::Hearts && s.phase == Phase::Play && s.give_dir) {
		fixed[(o + s.give_dir) & 3] |= s.given[o] & ~s.played;
	}

	int need[5];
	for (int p = 0; p < 4; ++p)
		need[p] = p == o ? 0 : count(s.hand[p]) - count(fixed[p]);
	need[4] = count(s.hole) - count(fixed[4]);

	uint64_t pool = t->deck & ~own & ~s.played;
	for (uint64_t f : fixed)
		pool &= ~f;

	int cards[64] = {};
	uint8_t can[64] = {};
	int n = 0;
	each(pool, [&](int c) {
		uint8_t m = 16;
		const int suit = esuit(c);
		for (int p = 0; p < 4; ++p)
			if (p != o && (suit < 0 || !(s.voids[p] & (1 << suit))))
				m |= uint8_t(1 << p);
		if (c == BIRD && s.phase != Phase::Bid)
			m &= 15;
		can[c] = m;
		cards[n++] = c;
	});

	uint64_t put[5];
	bool ok = false;
	for (int attempt = 0; attempt < 12 && !ok; ++attempt) {
		rng.shuffle(cards, n);
		std::stable_sort(cards, cards + n, [&](int a, int b) { return __builtin_popcount(can[a]) < __builtin_popcount(can[b]); });
		int room[5];
		for (int b = 0; b < 5; ++b) {
			put[b] = 0;
			room[b] = need[b];
		}
		ok = true;
		for (int i = 0; i < n && ok; ++i) {
			const int c = cards[i];
			int total = 0;
			for (int b = 0; b < 5; ++b)
				if (can[c] & (1 << b))
					total += room[b];
			int bin = -1;
			if (total > 0) {
				int r = int(rng.below(uint32_t(total)));
				for (int b = 0; b < 5 && bin < 0; ++b)
					if (can[c] & (1 << b)) {
						r -= room[b];
						if (r < 0)
							bin = b;
					}
			} else {
				for (int b = 0; b < 5 && bin < 0; ++b) {
					if (!(can[c] & (1 << b)))
						continue;
					each(put[b], [&](int d) {
						if (bin >= 0)
							return;
						for (int e = 0; e < 5; ++e)
							if (room[e] > 0 && (can[d] & (1 << e))) {
								put[b] &= ~bit(d);
								put[e] |= bit(d);
								--room[e];
								++room[b];
								bin = b;
								return;
							}
					});
				}
			}
			if (bin < 0) {
				ok = false;
				break;
			}
			put[bin] |= bit(c);
			--room[bin];
		}
	}
	if (!ok) {
		int i = 0;
		for (int b = 0; b < 5; ++b) {
			put[b] = 0;
			for (int k = 0; k < need[b]; ++k)
				put[b] |= bit(cards[i++]);
		}
	}
	for (int p = 0; p < 4; ++p)
		if (p != o)
			s.hand[p] = put[p] | fixed[p];
	s.hole = put[4] | fixed[4];

	if (s.phase == Phase::Give) {
		const int8_t keep = s.turn;
		for (int p = 0; p < keep; ++p) {
			if (p == o)
				continue;
			s.turn = int8_t(p);
			s.given[p] = move_mask(rollout_move(rng, Profile()));
		}
		s.turn = keep;
	} else if (s.phase == Phase::Play && s.kind == Kind::Hearts) {
		for (int p = 0; p < 4; ++p)
			if (p != o)
				s.given[p] = 0;
	}
	s.rng = Rng(rng.next());
}

uint64_t TrickGame::dealt_hand(int p) const {
	uint64_t h = s.hand[p];
	for (int i = 0; i < s.hist_n; ++i)
		if (s.hist_player[i] == p)
			h |= bit(s.hist_card[i]);
	return h;
}

double TrickGame::bid_log_likelihood(int p, const Profile &who) const {
	const double trust = who.confidence();
	const uint64_t h = dealt_hand(p);
	if (s.kind == Kind::Spades) {
		if (s.bid[p] < 0 || s.blind[p])
			return 0;
		if (s.bid[p] == 0)
			return -nil_risk(h) * 1.1;
		const double est = spades_tricks(h) + who.bid_bias * trust;
		const double sd = 0.75 + 0.35 * std::clamp(who.bid_spread, 0.3, 3.0);
		const double z = (s.bid[p] - est) / sd;
		return -0.5 * z * z;
	}
	if (s.kind == Kind::Blackbird) {
		if (p == s.bidder && s.phase != Phase::Bid)
			return 0;
		if (s.bid[p] < 0 && !s.passed[p])
			return 0;
		const double est = blackbird_points(h) + who.bid_bias * trust;
		double l = 0;
		if (s.bid[p] > 0)
			l += std::log(0.03 + sigmoid((est - s.bid[p] + 6) / 7.0));
		if (s.passed[p])
			l += std::log(0.03 + sigmoid((s.pass_level[p] - est + 4) / 8.0));
		return l;
	}
	if (s.kind == Kind::Euchre) {
		double l = 0;
		const int up = s.up_card / 13;
		const double seat = p == s.dealer ? 1.0 : ((p ^ s.dealer) & 1) ? -1.0 : 0.5;
		const double bias = who.bid_bias * trust;
		if (s.passed[p])
			l += std::log(0.05 + sigmoid((5.4 - euchre_strength(h, up) - seat - bias) / 0.8));
		if (p == s.bidder && s.trump >= 0) {
			const double lift = s.picked_up ? seat : 0.0;
			l += std::log(0.03 + sigmoid((euchre_strength(h, s.trump) + lift + bias - 4.9) / 0.8));
			if (s.alone == p)
				l += std::log(0.03 + sigmoid((euchre_strength(h, s.trump) - 7.6) / 0.8));
		}
		return l;
	}
	return 0;
}

double TrickGame::log_likelihood(int o, const Profiles &profiles) const {
	double l = 0;
	for (int p = 0; p < 4; ++p)
		if (p != o)
			l += bid_log_likelihood(p, profiles[size_t(p)]);
	if (s.hist_n == 0)
		return l;

	TrickGame g(*this);
	g.log = nullptr;
	TrickState &r = g.s;
	for (int p = 0; p < 4; ++p) {
		r.hand[p] = dealt_hand(p);
		r.tricks[p] = 0;
		r.points[p] = 0;
		r.voids[p] = 0;
		r.trick[p] = -1;
	}
	r.phase = Phase::Play;
	r.played = 0;
	r.hist_n = 0;
	r.trick_no = 0;
	r.trick_count = 0;
	r.best_player = -1;
	r.broken = false;
	r.leader = r.turn = r.first_leader;
	double plays = 0;
	for (int i = 0; i < s.hist_n; ++i) {
		const int c = s.hist_card[i];
		if (r.turn != o) {
			const uint64_t legal = g.legal_plays();
			if (!(legal & bit(c)))
				return l + plays - 20;
			if (legal & (legal - 1)) {
				const Profile &who = profiles[size_t(r.turn)];
				int cards[16];
				float v[16];
				int n = 0;
				int at = 0;
				each(legal, [&](int k) {
					if (k == c)
						at = n;
					cards[n++] = k;
				});
				g.play_logits(g.context(r.turn), cards, n, v, who);
				const float heat = 0.55f + 0.45f * float(std::clamp(who.temperature, 0.3, 3.0));
				float top = -1e9f;
				for (int k = 0; k < n; ++k)
					top = std::max(top, v[k]);
				float sum = 0;
				for (int k = 0; k < n; ++k)
					sum += std::exp((v[k] - top) / heat);
				const float prob = std::exp((v[at] - top) / heat) / sum;
				plays += std::log(0.04f + 0.96f * prob);
			}
		}
		if (i + 1 == s.hist_n)
			break;
		g.play_card(c);
	}
	return l + plays * 0.7;
}

void TrickGame::utilities(double *out) const {
	if (s.kind == Kind::Hearts) {
		if (s.match_done) {
			int low = 1 << 20;
			for (int v : s.scores)
				low = std::min(low, v);
			for (int p = 0; p < 4; ++p)
				out[p] = s.scores[p] == low ? 1.0 : 0.0;
			return;
		}
		int high = 0;
		for (int v : s.scores)
			high = std::max(high, v);
		const double k = 9.0 + 0.28 * std::max(0, rules.target - high);
		double sum = 0;
		for (int p = 0; p < 4; ++p)
			sum += out[p] = std::exp(-s.scores[p] / k);
		for (int p = 0; p < 4; ++p)
			out[p] /= sum;
		return;
	}
	double w;
	if (s.match_done) {
		w = s.scores[0] > s.scores[1] ? 1.0 : 0.0;
	} else {
		const double lead = std::max(s.scores[0], s.scores[1]);
		const double left = std::clamp((rules.target - lead) / double(rules.target), 0.0, 1.5);
		const double unit = s.kind == Kind::Euchre ? 1.6 : s.kind == Kind::Spades ? 60.0 : 55.0;
		double diff = s.scores[0] - s.scores[1];
		if (s.kind == Kind::Spades && rules.bags)
			diff -= (s.bags[0] - s.bags[1]) * 6.0;
		w = sigmoid(diff / (unit * (0.75 + 1.6 * std::sqrt(left))));
	}
	out[0] = out[2] = w;
	out[1] = out[3] = 1.0 - w;
}

void TrickGame::learn(Profiles &profiles) const {
	if (s.phase != Phase::Done)
		return;
	TrickGame g(*this);
	g.log = nullptr;
	TrickState &r = g.s;
	double regret[4] = {};
	int choices[4] = {};
	int leads[4] = {};
	int trump_leads[4] = {};
	for (int p = 0; p < 4; ++p) {
		r.hand[p] = dealt_hand(p);
		r.tricks[p] = 0;
		r.points[p] = 0;
		r.voids[p] = 0;
		r.trick[p] = -1;
	}
	r.phase = Phase::Play;
	r.played = 0;
	r.hist_n = 0;
	r.trick_no = 0;
	r.trick_count = 0;
	r.best_player = -1;
	r.broken = false;
	r.leader = r.turn = r.first_leader;
	for (int i = 0; i < s.hist_n; ++i) {
		const int c = s.hist_card[i];
		const int p = r.turn;
		const uint64_t legal = g.legal_plays();
		if (legal & (legal - 1)) {
			int cards[16];
			float v[16];
			int n = 0;
			int at = 0;
			each(legal, [&](int k) {
				if (k == c)
					at = n;
				cards[n++] = k;
			});
			g.play_logits(g.context(p), cards, n, v, profiles[size_t(p)]);
			regret[p] += *std::max_element(v, v + n) - v[at];
			++choices[p];
			if (r.trick_count == 0 && s.trump >= 0 && (r.hand[p] & suit_mask(s.trump))) {
				++leads[p];
				trump_leads[p] += esuit(c) == s.trump;
			}
		}
		if (i + 1 < s.hist_n)
			g.play_card(c);
	}
	for (int p = 0; p < 4; ++p) {
		Profile &w = profiles[size_t(p)];
		w.hands += 1;
		const double rate = std::max(0.04, 1.0 / (w.hands + 1.0));
		if (choices[p])
			Profile::blend(w.temperature, std::clamp(0.35 + regret[p] / choices[p], 0.3, 3.0), rate);
		if (leads[p])
			Profile::blend(w.trump_lead, double(trump_leads[p]) / leads[p], rate * 0.6);
		const uint64_t h = dealt_hand(p);
		if (s.kind == Kind::Spades) {
			Profile::blend(w.nil_rate, s.bid[p] == 0 ? 1.0 : 0.0, rate);
			if (s.bid[p] > 0) {
				const double d = s.bid[p] - spades_tricks(h);
				Profile::blend(w.bid_spread, std::fabs(d - w.bid_bias), rate);
				Profile::blend(w.bid_bias, std::clamp(d, -3.0, 3.0), rate);
			}
		} else if (s.kind == Kind::Blackbird && p != s.bidder && s.bid[p] > 0) {
			const double d = s.bid[p] - blackbird_points(h);
			Profile::blend(w.bid_bias, std::clamp(d, -40.0, 40.0), rate);
			Profile::blend(w.aggression, std::clamp(d / 20.0, -1.0, 1.0), rate);
		} else if (s.kind == Kind::Euchre && p == s.bidder) {
			const double d = 5.8 - euchre_strength(h, s.trump);
			Profile::blend(w.bid_bias, std::clamp(d, -2.5, 2.5), rate);
			Profile::blend(w.aggression, std::clamp(d / 2.0, -1.0, 1.0), rate);
		} else if (s.kind == Kind::Hearts) {
			Profile::blend(w.moon_rate, s.points[p] >= 20 ? 1.0 : 0.0, rate);
		}
	}
}

void TrickGame::forget(int o, double chance, Rng &rng) {
	for (int p = 0; p < 4; ++p)
		if (p != o)
			for (int suit = 0; suit < 4; ++suit)
				if ((s.voids[p] & (1 << suit)) && rng.unit() < chance)
					s.voids[p] &= uint8_t(~(1 << suit));
}

void TrickGame::view(View &v) const {
	static const char *names[] = { "bid", "nest", "name", "give", "order1", "order2", "dealer_discard", "play", "done" };
	v = View();
	v.phase = names[int(s.phase)];
	v.turn = turn();
	v.dealer = s.dealer;
	v.trump = s.trump;
	v.hand_no = s.hand_no;
	v.alone = s.alone;
	v.leader = s.leader;
	v.contract = s.high_bid;
	v.contract_player = s.bidder;
	v.broken = s.broken;
	v.up_card = s.phase == Phase::Order1 ? s.up_card : -1;
	v.hand_over = hand_over();
	v.match_over = s.match_done;
	for (int p = 0; p < 4; ++p) {
		v.scores.push_back(s.scores[p]);
		v.hand_scores.push_back(s.hand_scores[p]);
		v.bids.push_back(s.bid[p]);
		v.tricks.push_back(s.tricks[p]);
		v.bags.push_back(s.bags[p]);
		v.team.push_back(team_of(p));
		v.hands.push_back(to_list(s.hand[p]));
	}
	for (int i = 0, p = s.leader; i < 4; ++i, p = (p + 1) & 3)
		if (s.trick[p] >= 0)
			v.trick.push_back({ p, s.trick[p] });
	v.nest = to_list(s.hole);
	if (s.match_done) {
		if (s.kind == Kind::Hearts) {
			const int low = *std::min_element(s.scores, s.scores + 4);
			for (int p = 0; p < 4; ++p)
				if (s.scores[p] == low)
					v.winners.push_back(p);
		} else {
			const int team = s.scores[0] > s.scores[1] ? 0 : 1;
			v.winners = { team, team + 2 };
		}
	}
}

}
