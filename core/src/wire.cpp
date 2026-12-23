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
	if (!r.done() || !valid(n))
		return false;
	s = n;
	if (s.phase == Phase::Give) {
		TrickGame guess(*this);
		guess.log = nullptr;
		Rng rng = s.rng;
		for (int p = 0; p < n.turn; ++p)
			if (!s.given[p]) {
				guess.s.turn = int8_t(p);
				const Move m = guess.rollout_move(rng, Profile());
				for (int i = 0; i < m.n; ++i)
					s.given[p] |= uint64_t(1) << m.c[i];
			}
	}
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
	if (!r.done() || !valid(n))
		return false;
	s = n;
	if (sh)
		goal = shanghai_contract(s.hand_no);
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
	if (!r.done() || !valid(n))
		return false;
	s = n;
	return true;
}

}
