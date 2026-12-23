#pragma once
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace nf {

constexpr int MAX_PLAYERS = 6;

struct Rng {
	uint64_t s[2];
	explicit Rng(uint64_t seed = 1) {
		auto mix = [&seed]() {
			seed += 0x9E3779B97F4A7C15ull;
			uint64_t z = seed;
			z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
			z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
			return z ^ (z >> 31);
		};
		s[0] = mix();
		s[1] = mix();
	}
	uint64_t next() {
		uint64_t a = s[0];
		const uint64_t b = s[1];
		const uint64_t r = a + b;
		s[0] = b;
		a ^= a << 23;
		s[1] = a ^ b ^ (a >> 17) ^ (b >> 26);
		return r;
	}
	uint32_t below(uint32_t n) { return n ? uint32_t(((next() >> 32) * uint64_t(n)) >> 32) : 0; }
	double unit() { return double(next() >> 11) * 0x1.0p-53; }
	template <class T>
	void shuffle(T *v, int n) {
		for (int i = n - 1; i > 0; --i)
			std::swap(v[i], v[below(uint32_t(i + 1))]);
	}
};

enum class Mt : uint8_t {
	None,
	Bid,
	Pass,
	BlindNil,
	Order,
	NameSuit,
	Discard,
	Give,
	Play,
	DrawStock,
	DrawDiscard,
	Meld,
	LayOff,
	Buy,
	Decline,
	Keep,
	Roll,
	Bank,
};

struct Move {
	Mt type = Mt::None;
	uint8_t a = 0;
	uint8_t n = 0;
	uint8_t c[16] = {};

	static Move of(Mt t, int a = 0) {
		Move m;
		m.type = t;
		m.a = uint8_t(a);
		return m;
	}
	static Move card(Mt t, int card, int a = 0) {
		Move m = of(t, a);
		m.add(card);
		return m;
	}
	void add(int card) {
		if (n < 16)
			c[n++] = uint8_t(card);
	}
	void sort() {
		for (int i = 1; i < n; ++i)
			for (int j = i; j > 0 && c[j] < c[j - 1]; --j)
				std::swap(c[j], c[j - 1]);
	}
	bool operator==(const Move &o) const { return std::memcmp(this, &o, sizeof(Move)) == 0; }
	bool operator!=(const Move &o) const { return !(*this == o); }
};
static_assert(sizeof(Move) == 19, "Move must stay a packed value");

enum class Ev : uint8_t {
	HandStart,
	Deal,
	TurnUp,
	Bid,
	Pass,
	Trump,
	TakeNest,
	Give,
	Discard,
	Play,
	Trick,
	DrawStock,
	DrawDiscard,
	Meld,
	LayOff,
	Buy,
	Reshuffle,
	Roll,
	Keep,
	Bust,
	Bank,
	HandEnd,
	MatchEnd,
	Note,
};

struct Event {
	Ev type;
	int player = -1;
	int a = 0;
	int b = 0;
	std::vector<int> cards;
	std::string text;
};

struct MeldView {
	int owner = 0;
	bool run = false;
	std::vector<int> cards;
};

struct View {
	std::string phase;
	int turn = -1;
	int dealer = 0;
	int trump = -1;
	int contract = 0;
	int contract_player = -1;
	int alone = -1;
	int hand_no = 0;
	int up_card = -1;
	int stock = 0;
	int leader = -1;
	int kept_points = 0;
	int turn_points = 0;
	bool hand_over = false;
	bool match_over = false;
	bool broken = false;
	std::string contract_text;
	std::vector<int> winners;
	std::vector<int> scores;
	std::vector<int> hand_scores;
	std::vector<int> bids;
	std::vector<int> tricks;
	std::vector<int> bags;
	std::vector<int> buys_left;
	std::vector<int> team;
	std::vector<std::vector<int>> hands;
	std::vector<std::pair<int, int>> trick;
	std::vector<int> discards;
	std::vector<int> nest;
	std::vector<MeldView> melds;
	std::vector<int> dice;
	std::vector<int> dice_state;
};

struct Profile {
	double hands = 0;
	double bid_bias = 0;
	double bid_spread = 1.0;
	double temperature = 1.0;
	double aggression = 0;
	double nil_rate = 0.08;
	double moon_rate = 0.03;
	double trump_lead = 0.5;
	double pickup_rate = 0.35;
	double hold_rate = 0.3;
	double bank_at = 450;
	double wins = 0;
	double matches = 0;

	static void blend(double &v, double sample, double weight) { v += (sample - v) * weight; }
	double confidence() const { return hands / (hands + 12.0); }
};

using Profiles = std::array<Profile, MAX_PLAYERS>;

using Options = std::vector<std::pair<std::string, int>>;
inline int option(const Options &o, const char *key, int fallback) {
	for (auto &kv : o)
		if (kv.first == key)
			return kv.second;
	return fallback;
}

class Game {
public:
	std::vector<Event> *log = nullptr;

	virtual ~Game() = default;
	virtual std::unique_ptr<Game> clone() const = 0;
	virtual void assign(const Game &o) = 0;

	virtual int players() const = 0;
	virtual int team_of(int p) const { return p; }

	virtual void start_match(uint64_t seed) = 0;
	virtual void next_hand() = 0;

	virtual int turn() const = 0;
	virtual bool hand_over() const = 0;
	virtual bool match_over() const = 0;

	virtual bool is_legal(const Move &m) const = 0;
	virtual void apply(const Move &m) = 0;

	virtual void candidates(std::vector<Move> &out) const = 0;
	virtual void priors(const std::vector<Move> &moves, std::vector<float> &logits, const Profile &who) const = 0;
	virtual Move rollout_move(Rng &rng, const Profile &who) const = 0;

	virtual void determinize(int observer, Rng &rng) = 0;
	virtual double log_likelihood(int, const Profiles &) const { return 0.0; }
	virtual void utilities(double *out) const = 0;

	virtual void learn(Profiles &) const {}
	virtual void forget(int, double, Rng &) {}

	virtual void view(View &v) const = 0;

	virtual void reseed(uint64_t seed) = 0;
	virtual void conceal(int observer, Rng &rng) = 0;
	virtual void conceal(int observer, Event &e) const = 0;
	virtual void snapshot(std::vector<uint8_t> &out) const = 0;
	virtual bool restore(const uint8_t *data, size_t size) = 0;

protected:
	void emit(Ev t, int player = -1, int a = 0, int b = 0, std::vector<int> cards = {}, std::string text = {}) {
		if (log)
			log->push_back(Event{t, player, a, b, std::move(cards), std::move(text)});
	}
};

std::unique_ptr<Game> make_game(const std::string &kind, int players, const Options &options);

inline int std_suit(int id) { return (id % 54) >= 52 ? 4 : (id % 54) / 13; }
inline int std_rank(int id) { return (id % 54) >= 52 ? 0 : (id % 54) % 13 + 2; }
inline bool std_joker(int id) { return (id % 54) >= 52; }

}
