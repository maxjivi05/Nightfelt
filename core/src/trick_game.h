#pragma once
#include "game.h"

namespace nf {

enum class Kind : uint8_t { Blackbird, Spades, Hearts, Euchre };
enum class Phase : uint8_t { Bid, Nest, Name, Give, Order1, Order2, DealerDiscard, Play, Done };

struct Tables {
	int cards = 52;
	int suit_size = 13;
	uint64_t deck = 0;
	int8_t points[64] = {};
	int8_t esuit[5][64] = {};
	int8_t rank[5][64] = {};
	uint64_t mask[5][4] = {};
	uint64_t higher[5][64] = {};
};

struct TrickState {
	Kind kind = Kind::Spades;
	Phase phase = Phase::Bid;
	int8_t trump = -1;
	int8_t dealer = 0;
	int8_t turn = 0;
	int8_t leader = 0;
	int8_t first_leader = 0;
	int8_t trick_no = 0;
	int8_t trick_count = 0;
	int8_t trick[4] = { -1, -1, -1, -1 };
	int8_t best_player = -1;
	int8_t hand_size = 13;
	int8_t up_card = -1;
	int8_t bidder = -1;
	int8_t alone = -1;
	int8_t give_dir = 0;
	int8_t order_calls = 0;
	int8_t picked_up = 0;
	int8_t last_winner = -1;
	bool broken = false;
	bool match_done = false;
	int16_t high_bid = 0;
	int16_t bid[4] = { -1, -1, -1, -1 };
	int16_t pass_level[4] = {};
	bool passed[4] = {};
	bool blind[4] = {};
	int8_t tricks[4] = {};
	int16_t points[4] = {};
	uint8_t voids[4] = {};
	uint64_t hand[4] = {};
	uint64_t given[4] = {};
	uint64_t hole = 0;
	uint64_t played = 0;
	int8_t hist_player[60] = {};
	int8_t hist_card[60] = {};
	int hist_n = 0;
	int scores[4] = {};
	int hand_scores[4] = {};
	int bags[4] = {};
	int hand_no = 0;
	Rng rng;
};

class TrickGame final : public Game {
public:
	TrickGame(Kind kind, const Options &options);

	std::unique_ptr<Game> clone() const override;
	void assign(const Game &o) override;
	int players() const override { return 4; }
	int team_of(int p) const override { return s.kind == Kind::Hearts ? p : p & 1; }
	void start_match(uint64_t seed) override;
	void next_hand() override;
	int turn() const override { return s.phase == Phase::Done ? -1 : s.turn; }
	bool hand_over() const override { return s.phase == Phase::Done; }
	bool match_over() const override { return s.match_done; }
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

	const TrickState &state() const { return s; }
	uint64_t legal_plays() const;

private:
	struct Rules {
		int target = 500;
		int min_bid = 70;
		int max_bid = 120;
		int nest = 5;
		int ruleset = 0;
		bool blind_nil = true;
		bool bags = true;
		bool stick_dealer = true;
		bool jack_diamonds = false;
		bool open_first = false;
		int moon = 0;
	};

	struct Context {
		int me = 0;
		int partner = 2;
		uint64_t hand = 0;
		uint64_t legal = 0;
		uint64_t unseen = 0;
		int lead = -1;
		int best = -1;
		bool partner_best = false;
		int after = 0;
		int opp_after = 0;
		uint8_t after_mask = 0;
		int table_points = 0;
		int left = 0;
	};

	TrickState s;
	Rules rules;
	std::shared_ptr<const Tables> t;

	static std::shared_ptr<const Tables> build_tables(Kind kind, int ruleset);

	int ti() const { return s.trump + 1; }
	int esuit(int c) const { return t->esuit[ti()][c]; }
	int crank(int c) const { return t->rank[ti()][c]; }
	uint64_t suit_mask(int suit) const { return t->mask[ti()][suit]; }
	uint64_t higher(int c) const { return t->higher[ti()][c]; }
	bool beats(int c, int best) const;
	bool active(int p) const { return s.alone < 0 || ((s.alone + 2) & 3) != p; }
	int next_active(int p) const;

	void deal();
	void begin_play();
	void play_card(int c);
	void finish_trick();
	void finish_hand();
	void finish_gives();
	void take_nest(int player);
	void fix_trump(int suit);

	Context context(int me) const;
	void play_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const;
	void spades_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const;
	void hearts_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const;
	void euchre_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const;
	void blackbird_logits(const Context &x, const int *cards, int n, float *out, const Profile &who) const;
	float hold_chance(const Context &x, int c) const;

	double spades_tricks(uint64_t hand) const;
	double nil_risk(uint64_t hand) const;
	double blackbird_points(uint64_t hand, int *suit_out = nullptr) const;
	double euchre_strength(uint64_t hand, int trump) const;
	float give_value(uint64_t hand, int c) const;
	float nest_keep(uint64_t hand, int c, int trump) const;
	void give_candidates(std::vector<Move> &out) const;
	void nest_candidates(std::vector<Move> &out) const;
	uint64_t dealt_hand(int p) const;
	double bid_log_likelihood(int p, const Profile &who) const;
	void set_scores(int team, int delta);
	bool valid(const TrickState &n) const;
};

}
