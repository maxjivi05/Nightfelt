#include "wire.h"

#include "dice.h"
#include "rummy.h"
#include "trick_game.h"

#include <algorithm>

namespace nf {

namespace {

template <class A, class S>
void trick_fields(A &a, S &s) {
	a.io(s.kind);
	a.io(s.phase);
	a.io(s.trump);
	a.io(s.dealer);
	a.io(s.turn);
	a.io(s.leader);
	a.io(s.first_leader);
	a.io(s.trick_no);
	a.io(s.trick_count);
	a.io(s.trick);
	a.io(s.best_player);
	a.io(s.hand_size);
	a.io(s.up_card);
	a.io(s.bidder);
	a.io(s.alone);
	a.io(s.give_dir);
	a.io(s.order_calls);
	a.io(s.picked_up);
	a.io(s.last_winner);
	a.io(s.broken);
	a.io(s.match_done);
	a.io(s.high_bid);
	a.io(s.bid);
	a.io(s.pass_level);
	a.io(s.passed);
	a.io(s.blind);
	a.io(s.tricks);
	a.io(s.points);
	a.io(s.voids);
	a.io(s.hand);
	a.io(s.given);
	a.io(s.hole);
	a.io(s.played);
	a.list(s.hist_player, s.hist_n, 60);
	a.list(s.hist_card, s.hist_n, 60);
	a.io(s.scores);
	a.io(s.hand_scores);
	a.io(s.bags);
	a.io(s.hand_no);
	a.io(s.rng.s);
}

template <class A, class S>
void rummy_fields(A &a, S &s) {
	a.io(s.rng.s);
	a.list(s.stock, s.stock_n, RummyGame::MAX_CARDS);
	a.list(s.disc, s.disc_n, RummyGame::MAX_CARDS);
	for (int p = 0; p < MAX_PLAYERS; ++p) {
		a.list(s.hand[p], s.hand_n[p], RummyGame::MAX_HAND);
		a.io(s.known[p].w);
		a.io(s.thrown[p].c);
		a.io(s.thrown[p].n);
		a.io(s.refused[p].c);
		a.io(s.refused[p].n);
	}
	a.io(s.known_kind);
	a.io(s.left);
	a.io(s.old_cards.w);
	a.io(s.old_hidden);
	a.io(s.old_valid);
	a.io(s.stock_public);
	a.io(s.reshuffles);
	a.io(s.meld_n);
	if (s.meld_n > RummyGame::MAX_MELDS)
		return;
	for (int i = 0; i < s.meld_n; ++i) {
		auto &m = s.melds[i];
		a.io(m.owner);
		a.io(m.run);
		a.io(m.suit);
		a.io(m.lo);
		a.io(m.jokers);
		a.list(m.cards, m.n, 16);
	}
	a.io(s.down);
	a.io(s.acted_before);
	a.io(s.buys_left);
	a.io(s.score);
	a.io(s.hand_score);
	a.io(s.taken);
	a.io(s.turns);
	a.io(s.cur);
	a.io(s.asker);
	a.io(s.discarder);
	a.io(s.dealer);
	a.io(s.need_sets);
	a.io(s.need_runs);
	a.io(s.partial);
	a.io(s.phase);
	a.io(s.hand_no);
	a.io(s.hand_winner);
}

template <class A, class S>
void dice_fields(A &a, S &s) {
	a.io(s.rng.s);
	a.io(s.score);
	a.io(s.banked_sum);
	a.io(s.banked_n);
	a.io(s.turns);
	a.io(s.farkles);
	a.io(s.opened);
	a.io(s.dice);
	a.io(s.mark);
	a.io(s.turn_points);
	a.io(s.kept_points);
	a.io(s.cur);
	a.io(s.finisher);
	a.io(s.pending);
	a.io(s.sudden);
	a.io(s.phase);
}

template <class T>
bool within(T v, int low, int high) {
	return int(v) >= low && int(v) <= high;
}

template <class T>
bool within(const T *v, int n, int low, int high) {
	return std::all_of(v, v + n, [&](T x) { return within(x, low, high); });
}

void hide(Event &e, size_t from = 0) {
	for (size_t i = from; i < e.cards.size(); ++i)
		e.cards[i] = -1;
}

}

void TrickGame::conceal(int observer, Rng &rng) {
	determinize(observer, rng);
	for (int p = 0; p < 4; ++p)
		if (p != observer)
			s.given[p] = 0;
}

void TrickGame::conceal(int observer, Event &e) const {
	if (e.player == observer)
		return;
	if (e.type == Ev::Deal || e.type == Ev::Discard || (e.type == Ev::TakeNest && s.kind != Kind::Euchre) || (e.type == Ev::Give && e.a != observer))
		hide(e);
}

void TrickGame::snapshot(std::vector<uint8_t> &out) const {
	Writer w;
	trick_fields(w, s);
	out = std::move(w.out);
}

bool TrickGame::restore(const uint8_t *data, size_t size) {
	Reader r(data, size);
	TrickState n;
	trick_fields(r, n);
	if (!r.done() || n.kind != s.kind || n.phase > Phase::Done)
		return false;
	const uint64_t outside = ~t->deck;
	const bool seats = within(n.turn, 0, 3) && within(n.dealer, 0, 3) && within(n.leader, 0, 3) && within(n.first_leader, 0, 3) && within(n.bidder, -1, 3) && within(n.alone, -1, 3) && within(n.best_player, -1, 3) && within(n.last_winner, -1, 3) && within(n.give_dir, 0, 3) && within(n.hist_player, n.hist_n, 0, 3);
	const bool cards = within(n.trump, -1, 3) && within(n.up_card, -1, 63) && within(n.trick, 4, -1, 63) && within(n.hist_card, n.hist_n, 0, 63) && within(n.trick_count, 0, 4) && within(n.trick_no, 0, 13) && within(n.hand_size, 1, 13);
	uint64_t all = n.hole | n.played;
	uint64_t held = n.hole;
	bool apart = true;
	for (int p = 0; p < 4; ++p) {
		all |= n.hand[p] | n.given[p];
		apart = apart && !(held & n.hand[p]) && __builtin_popcountll(n.hand[p]) <= n.hand_size + 5;
		held |= n.hand[p];
	}
	const int phase = int(n.phase);
	const int allowed = n.kind == Kind::Blackbird ? 0b110000111 : n.kind == Kind::Spades ? 0b110000001 : n.kind == Kind::Hearts ? 0b110001000 : 0b111110100;
	const int laid = int(std::count_if(n.trick, n.trick + 4, [](int8_t c) { return c >= 0; }));
	apart = apart && seats && (n.phase != Phase::Play || (laid == n.trick_count && (!laid || n.trick[n.leader] >= 0)));
	apart = apart && (n.kind != Kind::Euchre || n.up_card >= 0);
	if (!seats || !cards || !apart || (all & outside) || !(allowed >> phase & 1))
		return false;
	s = n;
	return true;
}

void RummyGame::conceal(int observer, Rng &rng) {
	determinize(observer, rng);
	std::memset(s.seen, 0, sizeof(s.seen));
	for (int p = 0; p < np; ++p)
		if (p != observer)
			std::sort(s.hand[p], s.hand[p] + s.hand_n[p]);
}

void RummyGame::conceal(int observer, Event &e) const {
	if (e.player == observer)
		return;
	if (e.type == Ev::Deal || e.type == Ev::DrawStock)
		hide(e);
	else if (e.type == Ev::Buy)
		hide(e, 1);
}

void RummyGame::snapshot(std::vector<uint8_t> &out) const {
	Writer w;
	rummy_fields(w, s);
	out = std::move(w.out);
}

bool RummyGame::restore(const uint8_t *data, size_t size) {
	Reader r(data, size);
	State n;
	std::memset(static_cast<void *>(&n), 0, sizeof(n));
	rummy_fields(r, n);
	if (!r.done() || n.phase > MatchDone || n.meld_n > MAX_MELDS || !within(n.cur, 0, np - 1) || !within(n.asker, -1, np - 1) || !within(n.discarder, -1, np - 1) || !within(n.hand_winner, -1, np - 1) || !within(n.dealer, 0, np - 1) || n.hand_no < 0 || !within(n.taken, -1, cards - 1) || !within(n.need_sets, 0, 4) || !within(n.need_runs, 0, 4))
		return false;
	auto known = [&](const uint8_t *c, int count) { return within(c, count, 0, cards - 1); };
	bool fine = known(n.stock, n.stock_n) && known(n.disc, n.disc_n);
	for (int p = 0; p < MAX_PLAYERS; ++p)
		fine = fine && known(n.hand[p], n.hand_n[p]) && n.thrown[p].n < 2 * RING && n.refused[p].n < 2 * RING;
	for (int i = 0; i < n.meld_n; ++i)
		fine = fine && known(n.melds[i].cards, n.melds[i].n) && n.melds[i].owner < np && n.melds[i].suit < 4 && within(n.melds[i].lo, 0, 12) && n.melds[i].jokers <= n.melds[i].n;
	if (!fine)
		return false;
	s = n;
	if (sh)
		goal = shanghai_contract(std::clamp(int(s.hand_no), 1, 10));
	return true;
}

void DiceGame::conceal(int, Rng &rng) { s.rng = Rng(rng.next()); }

void DiceGame::conceal(int, Event &) const {}

void DiceGame::snapshot(std::vector<uint8_t> &out) const {
	Writer w;
	dice_fields(w, s);
	out = std::move(w.out);
}

bool DiceGame::restore(const uint8_t *data, size_t size) {
	Reader r(data, size);
	State n;
	std::memset(static_cast<void *>(&n), 0, sizeof(n));
	dice_fields(r, n);
	if (!r.done() || n.phase > Done || !within(n.cur, 0, np - 1) || !within(n.finisher, -1, np - 1))
		return false;
	for (int i = 0; i < 6; ++i)
		if (n.dice[i] < 1 || n.dice[i] > 6 || n.mark[i] > 2)
			return false;
	s = n;
	return true;
}

}
