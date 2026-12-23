#pragma once
#include "game.h"

namespace nf {

struct DiceTables;

int dice_keep_points(const uint8_t counts[6]);

class DiceGame : public Game {
public:
	enum Phase : uint8_t { MustRoll, MustKeep, Choose, Done };

	struct State {
		Rng rng;
		int32_t score[MAX_PLAYERS];
		int32_t banked_sum[MAX_PLAYERS];
		int16_t banked_n[MAX_PLAYERS];
		int16_t turns[MAX_PLAYERS];
		uint8_t farkles[MAX_PLAYERS];
		bool opened[MAX_PLAYERS];
		uint8_t dice[6];
		uint8_t mark[6];
		int32_t turn_points;
		int32_t kept_points;
		int8_t cur;
		int8_t finisher;
		uint8_t pending;
		bool sudden;
		uint8_t phase;
	};

	DiceGame(int players, const Options &options);

	std::unique_ptr<Game> clone() const override;
	void assign(const Game &o) override;
	int players() const override { return np; }
	void start_match(uint64_t seed) override;
	void next_hand() override {}
	int turn() const override { return s.phase == Done ? -1 : s.cur; }
	bool hand_over() const override { return s.phase == Done; }
	bool match_over() const override { return s.phase == Done; }
	bool is_legal(const Move &m) const override;
	void apply(const Move &m) override;
	void candidates(std::vector<Move> &out) const override;
	void priors(const std::vector<Move> &moves, std::vector<float> &logits, const Profile &who) const override;
	Move rollout_move(Rng &rng, const Profile &who) const override;
	void determinize(int observer, Rng &rng) override;
	void utilities(double *out) const override;
	void learn(Profiles &profiles) const override;
	void view(View &v) const override;
	void reseed(uint64_t seed) override { s.rng = Rng(seed); }
	void conceal(int observer, Rng &rng) override;
	void conceal(int observer, Event &e) const override;
	void snapshot(std::vector<uint8_t> &out) const override;
	bool restore(const uint8_t *data, size_t size) override;

	const State &state() const { return s; }
	State &state() { return s; }
	double expected_turn(bool opened) const;
	double roll_value(int points, int dice) const;
	double win_chance(int mine, int theirs) const;

private:
	int np;
	int target;
	int opening;
	bool triple;
	std::shared_ptr<const DiceTables> tables;
	State s;

	int free_dice() const;
	int next_dice() const;
	bool may_bank() const;
	int combo() const;
	bool closing(int points) const;
	int best_other() const;
	int runners_up() const;
	double bank_chance(int points) const;
	double roll_chance(int points, int dice) const;
	double worth(int points, int dice) const;
	float bank_logit(const Profile &who) const;
	Move keep_move(int combo, int count) const;
	void end_turn();
	bool valid(const State &n) const;
};

}
