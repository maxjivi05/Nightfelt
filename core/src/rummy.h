#pragma once
#include "game.h"

namespace nf {

struct CardSet {
	uint64_t w[3] = { 0, 0, 0 };
	void set(int i) { w[i >> 6] |= 1ull << (i & 63); }
	void clear(int i) { w[i >> 6] &= ~(1ull << (i & 63)); }
	bool has(int i) const { return (w[i >> 6] >> (i & 63)) & 1; }
	int count() const { return __builtin_popcountll(w[0]) + __builtin_popcountll(w[1]) + __builtin_popcountll(w[2]); }
};

struct RummyHand {
	uint16_t p1[4] = {};
	uint16_t p2[4] = {};
	uint16_t p3[4] = {};
	int jokers = 0;
	void add(int suit, int pos) {
		const uint16_t b = uint16_t(1u << pos);
		p3[suit] |= p2[suit] & b;
		p2[suit] |= p1[suit] & b;
		p1[suit] |= b;
	}
	void remove(int suit, unsigned mask) {
		const uint16_t m = uint16_t(mask);
		p1[suit] = uint16_t((p1[suit] & ~m) | (p2[suit] & m));
		p2[suit] = uint16_t((p2[suit] & ~m) | (p3[suit] & m));
		p3[suit] = uint16_t(p3[suit] & ~m);
	}
	int at(int suit, int pos) const { return ((p1[suit] >> pos) & 1) + ((p2[suit] >> pos) & 1) + ((p3[suit] >> pos) & 1); }
	int rank(int pos) const { return at(0, pos) + at(1, pos) + at(2, pos) + at(3, pos); }
};

struct ContractPiece {
	bool run = false;
	int8_t suit = 0;
	int8_t pos = 0;
	int8_t len = 0;
	int8_t jokers = 0;
	uint16_t natural = 0;
};

struct ContractPlan {
	int n = 0;
	ContractPiece piece[4];
};

struct Contract {
	int sets;
	int runs;
	int len;
};

Contract shanghai_contract(int deal);
int joker_limit(int length);
bool solve_contract(const RummyHand &hand, Contract need, ContractPlan *plan, bool best);
int best_cover(const uint16_t hand[4], int card_bonus, uint16_t runs[4], uint16_t sets[4]);
int rummy_points(bool shanghai, int card);

class RummyGame : public Game {
public:
	static constexpr int MAX_HAND = 64;
	static constexpr int MAX_MELDS = 24;
	static constexpr int MAX_CARDS = 162;
	static constexpr int RING = 6;
	static constexpr int MAX_RESHUFFLES = 2;
	static constexpr int TURN_CAP = 400;

	enum Phase : uint8_t { Draw, Play, BuyAsk, HandDone, MatchDone };

	struct Meld {
		uint8_t owner;
		uint8_t run;
		uint8_t suit;
		int8_t lo;
		uint8_t n;
		uint8_t jokers;
		uint8_t cards[16];
	};

	struct Ring {
		uint8_t c[RING];
		uint8_t n;
		void push(int card) {
			c[n % RING] = uint8_t(card);
			n = uint8_t(n + 1 >= 2 * RING ? n + 1 - RING : n + 1);
		}
		int size() const { return n < RING ? n : RING; }
		int recent(int i) const { return c[(n - 1 - i) % RING]; }
	};

	struct Seen {
		float draws, picks, hold_chances, holds, discards, regret, buy_chances, buys;
	};

	struct State {
		Rng rng;
		uint8_t stock[MAX_CARDS];
		uint8_t disc[MAX_CARDS];
		int16_t stock_n;
		int16_t disc_n;
		uint8_t hand[MAX_PLAYERS][MAX_HAND];
		uint8_t hand_n[MAX_PLAYERS];
		CardSet known[MAX_PLAYERS];
		uint8_t known_kind[53];
		uint8_t left[53];
		CardSet old_cards;
		int16_t old_hidden[MAX_PLAYERS];
		bool old_valid;
		bool stock_public;
		uint8_t reshuffles;
		Meld melds[MAX_MELDS];
		uint8_t meld_n;
		bool down[MAX_PLAYERS];
		bool acted_before[MAX_PLAYERS];
		uint8_t buys_left[MAX_PLAYERS];
		Ring thrown[MAX_PLAYERS];
		Ring refused[MAX_PLAYERS];
		Seen seen[MAX_PLAYERS];
		int32_t score[MAX_PLAYERS];
		int32_t hand_score[MAX_PLAYERS];
		int16_t taken;
		int16_t turns;
		int8_t cur;
		int8_t asker;
		int8_t discarder;
		int8_t dealer;
		int8_t need_sets;
		int8_t need_runs;
		bool partial;
		uint8_t phase;
		int16_t hand_no;
		int8_t hand_winner;
	};

	RummyGame(bool shanghai, int players, const Options &options);

	std::unique_ptr<Game> clone() const override;
	void assign(const Game &o) override;
	int players() const override { return np; }
	void start_match(uint64_t seed) override;
	void next_hand() override;
	int turn() const override;
	bool hand_over() const override { return s.phase >= HandDone; }
	bool match_over() const override { return s.phase == MatchDone; }
	bool is_legal(const Move &m) const override;
	void apply(const Move &m) override;
	void candidates(std::vector<Move> &out) const override;
	void priors(const std::vector<Move> &moves, std::vector<float> &logits, const Profile &who) const override;
	Move rollout_move(Rng &rng, const Profile &who) const override;
	void determinize(int observer, Rng &rng) override;
	double log_likelihood(int observer, const Profiles &profiles) const override;
	void utilities(double *out) const override;
	void learn(Profiles &profiles) const override;
	void forget(int observer, double chance, Rng &rng) override;
	void view(View &v) const override;
	void reseed(uint64_t seed) override { s.rng = Rng(seed); }
	void conceal(int observer, Rng &rng) override;
	void conceal(int observer, Event &e) const override;
	void snapshot(std::vector<uint8_t> &out) const override;
	bool restore(const uint8_t *data, size_t size) override;

	const State &state() const { return s; }
	State &state() { return s; }
	int deck_size() const { return cards; }
	Contract contract() const { return goal; }
	void refresh_counts();

private:
	bool sh;
	int np;
	int cards;
	int target;
	int deals;
	int buys;
	int penalty;
	bool bonus;
	bool shuffle_again;
	Contract goal;
	State s;

	struct Live {
		int8_t c[53];
		int8_t rank[13];
	};
	struct Table {
		uint16_t nat[4];
		uint16_t run_end[4];
		bool joker;
	};
	struct Plan {
		float cost;
		uint16_t used[4];
		uint16_t set_ranks;
	};

	int kind(int card) const;
	int points(int card) const;
	void deal();
	void begin_turn(int p);
	int draw_one(int p);
	void reshuffle();
	void finish_draw();
	void advance_buy(int from);
	bool can_buy(int p) const;
	void take_top(int p);
	void take_out(int p, int card);
	void after_table(int p);
	void end_hand(int winner, bool blocked);
	bool parse_meld(const Move &m, Meld &out) const;
	bool lay_ok(const Meld &m, int card) const;
	int lay_side(const Meld &m, const Move &move) const;
	int lay_target(int card) const;
	bool holds(int p, int card) const;
	RummyHand masks(int p) const;
	Live live_for(int p) const;
	Table table() const;
	Plan plan(const RummyHand &h, const Live &l, int size) const;
	float potential(const RummyHand &h, const Live &l, const Table &t, int suit, int pos) const;
	void discard_scores(int p, float *out) const;
	int split(const RummyHand &h, const Table &t, uint16_t runs[4], uint16_t sets[4], uint16_t lay[4]) const;
	int cover_melds(const uint16_t runs[4], const uint16_t sets[4], Move *out) const;
	Move contract_meld(int p, const ContractPiece &piece) const;
	float draw_score(int p, const Profile &who) const;
	float buy_score(int p, const Profile &who) const;
	bool may_discard(int p, int card) const;
	int least_other_hand(int p) const;
	float hold_chance(int p, int rest, const Profile &who) const;
	bool find_lay(int p, Move &out) const;
	double contract_likelihood(int p, const RummyHand &h, double pickup, double sharp) const;
	void note_discard(int p, int card);
	bool meld_ok(const Meld &m) const;
	bool valid(const State &n) const;
};

}
