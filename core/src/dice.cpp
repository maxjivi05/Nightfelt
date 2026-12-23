#include "dice.h"

#include <algorithm>
#include <map>
#include <mutex>

namespace nf {

namespace {

constexpr int UNIT = 50;
constexpr int SPAN = 400;
constexpr int GRID = 200;
constexpr int STYLES = 11;
constexpr float STYLE[STYLES] = { 0.45f, 0.6f, 0.75f, 0.87f, 0.95f, 1.0f, 1.06f, 1.15f, 1.3f, 1.6f, 2.2f };

struct Combo {
	float chance = 0;
	uint8_t dice = 0;
	int16_t best[7] = {};
	uint8_t keep[7][6] = {};
};

inline int face_points(int face, int n) {
	static const int many[7] = { 0, 0, 0, 0, 1000, 2000, 3000 };
	const int single = face == 0 ? 100 : face == 4 ? 50 : 0;
	if (n < 3)
		return n * single;
	const int three = face == 0 ? 1000 : (face + 1) * 100;
	return std::max(n == 3 ? three : many[n], three + (n - 3) * single);
}

struct Combos {
	std::vector<Combo> list;
	std::vector<int16_t> index;
	int first[8] = {};
	float reach[7][SPAN + 1];

	static int key(const uint8_t c[6]) { return c[0] + 7 * (c[1] + 7 * (c[2] + 7 * (c[3] + 7 * (c[4] + 7 * c[5])))); }

	Combos() :
			index(117649, -1) {
		for (int n = 1; n <= 6; ++n) {
			first[n] = int(list.size());
			uint8_t c[6];
			auto fill = [&](auto &&self, int face, int left) -> void {
				if (face == 5) {
					c[5] = uint8_t(left);
					add(c, n);
					return;
				}
				for (int k = 0; k <= left; ++k) {
					c[face] = uint8_t(k);
					self(self, face + 1, left - k);
				}
			};
			fill(fill, 0, n);
		}
		first[7] = int(list.size());
		for (int d = 0; d <= 6; ++d)
			reach[d][0] = 1.0f;
		for (int need = 1; need <= SPAN; ++need) {
			reach[0][need] = 0;
			for (int d = 1; d <= 6; ++d) {
				double sum = 0;
				for (int i = first[d]; i < first[d + 1]; ++i) {
					const Combo &v = list[size_t(i)];
					float top = 0;
					for (int k = 1; k <= d; ++k)
						if (v.best[k])
							top = std::max(top, reach[k == d ? 6 : d - k][std::max(0, need - v.best[k] / UNIT)]);
					sum += double(v.chance) * top;
				}
				reach[d][need] = float(sum);
			}
		}
	}

	void add(const uint8_t c[6], int n) {
		static const double fact[7] = { 1, 1, 2, 6, 24, 120, 720 };
		Combo v;
		v.dice = uint8_t(n);
		double ways = fact[n];
		for (int f = 0; f < 6; ++f)
			ways /= fact[c[f]];
		v.chance = float(ways / std::pow(6.0, n));
		uint8_t k[6];
		auto pick = [&](auto &&self, int face, int used) -> void {
			if (face == 6) {
				if (used == 0)
					return;
				const int points = dice_keep_points(k);
				if (points > v.best[used]) {
					v.best[used] = int16_t(points);
					std::copy(k, k + 6, v.keep[used]);
				}
				return;
			}
			for (int i = 0; i <= c[face]; ++i) {
				k[face] = uint8_t(i);
				self(self, face + 1, used + i);
			}
		};
		pick(pick, 0, 0);
		index[size_t(key(c))] = int16_t(list.size());
		list.push_back(v);
	}

	float hit(int dice, int points) const { return reach[dice][std::clamp((points + UNIT - 1) / UNIT, 0, SPAN)]; }
};

const Combos &combos() {
	static const Combos c;
	return c;
}

}

struct DiceTables {
	int unit;
	int opening;
	float roll[2][7][SPAN + 1];
	float win[GRID][GRID];
	uint8_t style[GRID][GRID];

	DiceTables(int open, int target) :
			unit(UNIT * std::max(1, (target + UNIT * GRID - 1) / (UNIT * GRID))), opening(open) {
		const Combos &c = combos();
		for (int side = 0; side < 2; ++side) {
			const int gate = side ? 0 : (opening + UNIT - 1) / UNIT;
			for (int d = 0; d <= 6; ++d)
				roll[side][d][SPAN] = 0;
			for (int t = SPAN - 1; t >= 0; --t) {
				roll[side][0][t] = 0;
				for (int d = 1; d <= 6; ++d) {
					double sum = 0;
					for (int i = c.first[d]; i < c.first[d + 1]; ++i) {
						const Combo &v = c.list[size_t(i)];
						float top = 0;
						for (int k = 1; k <= d; ++k)
							if (v.best[k])
								top = std::max(top, value(side, k == d ? 6 : d - k, t + v.best[k] / UNIT, gate));
						sum += double(v.chance) * top;
					}
					roll[side][d][t] = float(sum);
				}
			}
		}
		solve_race(target);
	}

	float value(int side, int d, int t, int gate) const {
		if (t >= SPAN)
			return float(t * UNIT);
		return t >= gate ? std::max(float(t * UNIT), roll[side][d][t]) : roll[side][d][t];
	}

	void outcomes(int side, float lean, float *out) const {
		const Combos &c = combos();
		const int gate = side ? 0 : (opening + UNIT - 1) / UNIT;
		std::vector<float> mass(size_t((SPAN + 1) * 7), 0.0f);
		std::fill(out, out + GRID + 1, 0.0f);
		mass[6] = 1.0f;
		for (int t = 0; t < SPAN; ++t)
			for (int d = 1; d <= 6; ++d) {
				const float m = mass[size_t(t * 7 + d)];
				if (m < 1e-9f)
					continue;
				for (int i = c.first[d]; i < c.first[d + 1]; ++i) {
					const Combo &v = c.list[size_t(i)];
					const float share = m * v.chance;
					float top = -1;
					int to = 0;
					int dice = 0;
					for (int k = 1; k <= d; ++k)
						if (v.best[k]) {
							const int nt = t + v.best[k] / UNIT;
							const int nd = k == d ? 6 : d - k;
							const float w = value(side, nd, nt, gate);
							if (w > top) {
								top = w;
								to = nt;
								dice = nd;
							}
						}
					if (top < 0) {
						out[0] += share;
					} else if (to >= SPAN || (to >= gate && float(to * UNIT) >= lean * roll[side][dice][to])) {
						out[std::min(GRID, std::max(1, to * UNIT / unit))] += share;
					} else {
						mass[size_t(to * 7 + dice)] += share;
					}
				}
			}
	}

	void solve_race(int target) {
		const Combos &c = combos();
		const int size = std::min(GRID, (target + unit - 1) / unit);
		std::vector<float> spread(size_t(2 * STYLES * (GRID + 1)));
		int longest = 0;
		for (int side = 0; side < 2; ++side)
			for (int g = 0; g < STYLES; ++g) {
				float *row = &spread[size_t((side * STYLES + g) * (GRID + 1))];
				outcomes(side, STYLE[g], row);
				float tail = 0;
				int end = GRID;
				while (end > 1 && tail + row[end] < 1e-4f)
					tail += row[end--];
				row[end] += tail;
				for (int i = end + 1; i <= GRID; ++i)
					row[i] = 0;
				longest = std::max(longest, end);
			}
		std::fill(&win[0][0], &win[0][0] + GRID * GRID, 0.5f);
		std::fill(&style[0][0], &style[0][0] + GRID * GRID, uint8_t(5));
		std::vector<float> after(size_t(GRID + 1));
		float gain[2][STYLES];
		auto fill = [&](int a, int b, float *sum) {
			for (int t = 1; t <= longest; ++t) {
				const int total = a + t;
				if (total >= size) {
					const int need = (total - b) * unit;
					after[size_t(t)] = 1.0f - 0.5f * (c.hit(6, need) + c.hit(6, need + UNIT));
				} else {
					after[size_t(t)] = 1.0f - win[b][total];
				}
			}
			const int side = a > 0;
			for (int g = 0; g < STYLES; ++g) {
				const float *row = &spread[size_t((side * STYLES + g) * (GRID + 1))];
				float v = 0;
				for (int t = 1; t <= longest; ++t)
					v += row[t] * after[size_t(t)];
				sum[g] = v;
			}
		};
		auto choose = [&](int a, int b, const float *sum, float other) {
			const int side = a > 0;
			float top = -1;
			for (int g = 0; g < STYLES; ++g) {
				const float v = sum[g] + spread[size_t((side * STYLES + g) * (GRID + 1))] * (1.0f - other);
				if (v > top) {
					top = v;
					style[a][b] = uint8_t(g);
				}
			}
			return top;
		};
		for (int sum = 2 * (size - 1); sum >= 0; --sum)
			for (int a = std::max(0, sum - size + 1); a <= sum / 2; ++a) {
				const int b = sum - a;
				fill(a, b, gain[0]);
				fill(b, a, gain[1]);
				float x = 0.5f;
				float y = 0.5f;
				for (int i = 0; i < 12; ++i) {
					x = choose(a, b, gain[0], y);
					y = a == b ? x : choose(b, a, gain[1], x);
				}
				win[a][b] = x;
				win[b][a] = y;
			}
	}

	int cell(int score) const { return std::clamp(score / unit, 0, GRID - 1); }
};

namespace {

std::shared_ptr<const DiceTables> shared_tables(int opening, int target) {
	static std::mutex lock;
	static std::map<std::pair<int, int>, std::shared_ptr<const DiceTables>> made;
	std::lock_guard<std::mutex> hold(lock);
	auto &slot = made[{ opening, target }];
	if (!slot)
		slot = std::make_shared<DiceTables>(opening, target);
	return slot;
}

}

int dice_keep_points(const uint8_t counts[6]) {
	int total = 0;
	int pairs = 0;
	int triples = 0;
	int singles = 0;
	int fours = 0;
	int sum = 0;
	bool all = true;
	for (int f = 0; f < 6; ++f) {
		const int n = counts[f];
		total += n;
		singles += n == 1;
		pairs += n == 2;
		triples += n == 3;
		fours += n == 4;
		if (n) {
			const int p = face_points(f, n);
			all = all && p > 0;
			sum += p;
		}
	}
	int best = all ? sum : 0;
	if (total == 6) {
		if (singles == 6 || pairs == 3 || (fours == 1 && pairs == 1))
			best = std::max(best, 1500);
		if (triples == 2)
			best = std::max(best, 2500);
	}
	return best;
}

DiceGame::DiceGame(int players, const Options &options) :
		np(std::clamp(players, 2, MAX_PLAYERS)) {
	target = std::clamp(option(options, "target", 10000), 500, 100000);
	opening = std::clamp(option(options, "opening", 500), 0, 5000);
	triple = option(options, "three_farkles", 0) != 0;
	tables = shared_tables(opening, target);
	std::memset(static_cast<void *>(&s), 0, sizeof(s));
	s.phase = Done;
	s.finisher = -1;
}

std::unique_ptr<Game> DiceGame::clone() const {
	auto g = std::make_unique<DiceGame>(*this);
	g->log = nullptr;
	return g;
}

void DiceGame::assign(const Game &o) {
	const DiceGame &g = static_cast<const DiceGame &>(o);
	np = g.np;
	target = g.target;
	opening = g.opening;
	triple = g.triple;
	if (tables != g.tables)
		tables = g.tables;
	s = g.s;
}

void DiceGame::start_match(uint64_t seed) {
	std::memset(static_cast<void *>(&s), 0, sizeof(s));
	s.rng = Rng(seed);
	s.cur = int8_t(s.rng.below(uint32_t(np)));
	s.finisher = -1;
	for (int i = 0; i < 6; ++i)
		s.dice[i] = uint8_t(i + 1);
	s.phase = MustRoll;
	for (int p = 0; p < np; ++p)
		s.opened[p] = opening == 0;
	if (log)
		emit(Ev::HandStart, s.cur, 1);
}

int DiceGame::free_dice() const {
	int n = 0;
	for (int i = 0; i < 6; ++i)
		n += s.mark[i] == 0;
	return n;
}

int DiceGame::next_dice() const {
	const int n = free_dice();
	return n ? n : 6;
}

bool DiceGame::may_bank() const { return s.opened[s.cur] || s.turn_points + s.kept_points >= opening; }

int DiceGame::combo() const {
	uint8_t c[6] = {};
	for (int i = 0; i < 6; ++i)
		if (s.mark[i] != 2)
			++c[s.dice[i] - 1];
	return combos().index[size_t(Combos::key(c))];
}

bool DiceGame::is_legal(const Move &m) const {
	switch (m.type) {
		case Mt::Roll:
			return s.phase == MustRoll || s.phase == Choose;
		case Mt::Bank:
			return s.phase == Choose && may_bank();
		case Mt::Keep: {
			if ((s.phase != MustKeep && s.phase != Choose) || m.n < 1 || m.n > 6)
				return false;
			uint8_t c[6] = {};
			unsigned seen = 0;
			for (int i = 0; i < m.n; ++i) {
				const int d = m.c[i];
				if (d > 5 || (seen >> d & 1) || s.mark[d] == 2)
					return false;
				seen |= 1u << d;
				++c[s.dice[d] - 1];
			}
			return dice_keep_points(c) > 0;
		}
		default:
			return false;
	}
}

void DiceGame::end_turn() {
	const int p = s.cur;
	++s.turns[p];
	s.turn_points = 0;
	s.kept_points = 0;
	std::memset(s.mark, 0, sizeof(s.mark));
	s.phase = MustRoll;
	if (s.finisher < 0) {
		if (s.score[p] < target) {
			s.cur = int8_t((p + 1) % np);
			return;
		}
		s.finisher = int8_t(p);
		s.pending = uint8_t((1u << np) - 1);
		if (log)
			emit(Ev::Note, p, 0, 0, {}, "final_round");
	}
	s.pending = uint8_t(s.pending & ~(1u << p));
	if (s.pending == 0) {
		int top = s.score[0];
		for (int q = 1; q < np; ++q)
			top = std::max(top, s.score[q]);
		unsigned tied = 0;
		for (int q = 0; q < np; ++q)
			if (s.score[q] == top)
				tied |= 1u << q;
		if ((tied & (tied - 1)) == 0) {
			s.phase = Done;
			if (log) {
				const int w = __builtin_ctz(tied);
				emit(Ev::MatchEnd, w, w, 0, { w });
			}
			return;
		}
		s.sudden = true;
		s.pending = uint8_t(tied);
		if (log)
			emit(Ev::Note, -1, int(tied), 0, {}, "sudden_death");
	}
	int q = p;
	do
		q = (q + 1) % np;
	while (!(s.pending >> q & 1));
	s.cur = int8_t(q);
}

void DiceGame::apply(const Move &m) {
	const int p = s.cur;
	if (m.type == Mt::Roll) {
		s.turn_points += s.kept_points;
		s.kept_points = 0;
		if (s.phase == MustRoll || free_dice() == 0)
			std::memset(s.mark, 0, sizeof(s.mark));
		uint8_t c[6] = {};
		int mask = 0;
		for (int i = 0; i < 6; ++i) {
			if (s.mark[i]) {
				s.mark[i] = 2;
				continue;
			}
			s.dice[i] = uint8_t(1 + s.rng.below(6));
			++c[s.dice[i] - 1];
			mask |= 1 << i;
		}
		s.phase = MustKeep;
		if (log) {
			std::vector<int> faces;
			for (int i = 0; i < 6; ++i)
				if (mask >> i & 1)
					faces.push_back(s.dice[i]);
			const int n = int(faces.size());
			emit(Ev::Roll, p, n, mask, std::move(faces));
		}
		const Combo &v = combos().list[size_t(combos().index[size_t(Combos::key(c))])];
		for (int k = 1; k <= v.dice; ++k)
			if (v.best[k])
				return;
		int fine = 0;
		if (++s.farkles[p] >= 3 && triple) {
			fine = 1000;
			s.score[p] -= fine;
			s.farkles[p] = 0;
		}
		if (log)
			emit(Ev::Bust, p, s.turn_points, fine);
		end_turn();
	} else if (m.type == Mt::Keep) {
		uint8_t c[6] = {};
		int mask = 0;
		for (int i = 0; i < 6; ++i)
			if (s.mark[i] == 1)
				s.mark[i] = 0;
		for (int i = 0; i < m.n; ++i) {
			s.mark[m.c[i]] = 1;
			++c[s.dice[m.c[i]] - 1];
			mask |= 1 << m.c[i];
		}
		s.kept_points = dice_keep_points(c);
		s.phase = Choose;
		if (log) {
			std::vector<int> faces;
			for (int i = 0; i < 6; ++i)
				if (mask >> i & 1)
					faces.push_back(s.dice[i]);
			emit(Ev::Keep, p, s.kept_points, mask, std::move(faces));
		}
	} else if (m.type == Mt::Bank) {
		const int points = s.turn_points + s.kept_points;
		s.score[p] += points;
		s.opened[p] = true;
		s.farkles[p] = 0;
		if (s.finisher < 0) {
			s.banked_sum[p] += points;
			++s.banked_n[p];
		}
		if (log)
			emit(Ev::Bank, p, points);
		end_turn();
	}
}

int DiceGame::best_other() const {
	int top = -1000000;
	for (int q = 0; q < np; ++q)
		if (q != s.cur)
			top = std::max(top, s.score[q]);
	return top;
}

int DiceGame::runners_up() const {
	const unsigned base = s.finisher < 0 ? (1u << np) - 1 : s.pending;
	return int(base & ~(1u << s.cur));
}

bool DiceGame::closing(int points) const { return s.finisher >= 0 || s.score[s.cur] + points >= target; }

double DiceGame::bank_chance(int points) const {
	const int total = s.score[s.cur] + points;
	const int top = best_other();
	if (total < top || (!s.opened[s.cur] && points < opening))
		return 0;
	double chance = total == top ? 0.5 : 1.0;
	for (unsigned m = unsigned(runners_up()); m; m &= m - 1) {
		const int need = total - s.score[__builtin_ctz(m)];
		chance *= 1.0 - 0.5 * double(combos().hit(6, need) + combos().hit(6, need + UNIT));
	}
	return chance;
}

double DiceGame::roll_chance(int points, int dice) const {
	const Combos &c = combos();
	const int need = std::max(best_other() - s.score[s.cur] + UNIT, s.opened[s.cur] ? 0 : opening);
	const double later = runners_up() ? bank_chance(std::max(need, points)) : 1.0;
	if (!runners_up())
		return points >= need ? 0.0 : double(c.hit(dice, need - points));
	double sum = 0;
	for (int i = c.first[dice]; i < c.first[dice + 1]; ++i) {
		const Combo &v = c.list[size_t(i)];
		double top = 0;
		for (int k = 1; k <= dice; ++k)
			if (v.best[k]) {
				const int t = points + v.best[k];
				top = std::max(top, t >= need ? bank_chance(t) : later * double(c.hit(k == dice ? 6 : dice - k, need - t)));
			}
		sum += double(v.chance) * top;
	}
	return sum;
}

double DiceGame::worth(int points, int dice) const {
	if (closing(points)) {
		const int need = best_other() - s.score[s.cur] + UNIT;
		if (points >= need)
			return std::max(bank_chance(points), runners_up() ? 0.0 : 1.0);
		return std::max(bank_chance(points), double(combos().hit(dice, need - points)) * (runners_up() ? 0.8 : 1.0));
	}
	const int side = s.opened[s.cur];
	return double(tables->value(side, dice, std::min(points / UNIT, SPAN), side ? 0 : (opening + UNIT - 1) / UNIT));
}

float DiceGame::bank_logit(const Profile &who) const {
	if (!may_bank())
		return -20.0f;
	const int points = s.turn_points + s.kept_points;
	const int dice = next_dice();
	if (closing(points))
		return std::clamp(float(16.0 * (bank_chance(points) - roll_chance(points, dice))), -6.0f, 6.0f) + (bank_chance(points) <= 0 ? -6.0f : 0.0f);
	const int side = s.opened[s.cur];
	const int g = tables->style[side ? std::max(1, tables->cell(s.score[s.cur])) : 0][tables->cell(best_other())];
	const float cont = STYLE[g] * float(roll_value(points, dice));
	float v = std::clamp(14.0f * (float(points) / std::max(1.0f, cont) - 1.0f), -5.0f, 5.0f);
	if (who.hands > 0) {
		const float trust = float(who.confidence());
		const float mark = float(who.bank_at) * (dice == 6 ? 1.6f : dice >= 4 ? 1.1f : dice == 3 ? 1.0f : 0.8f);
		v += trust * (std::clamp(8.0f * (float(points) / std::max(50.0f, mark) - 1.0f), -5.0f, 5.0f) - v);
	}
	return v;
}

Move DiceGame::keep_move(int which, int count) const {
	uint8_t want[6];
	std::copy_n(combos().list[size_t(which)].keep[count], 6, want);
	Move m = Move::of(Mt::Keep);
	for (int i = 0; i < 6; ++i)
		if (s.mark[i] != 2 && want[s.dice[i] - 1]) {
			--want[s.dice[i] - 1];
			m.add(i);
		}
	return m;
}

void DiceGame::candidates(std::vector<Move> &out) const {
	out.clear();
	if (s.phase == MustRoll) {
		out.push_back(Move::of(Mt::Roll));
	} else if (s.phase == Choose) {
		out.push_back(Move::of(Mt::Roll));
		if (may_bank())
			out.push_back(Move::of(Mt::Bank));
	} else if (s.phase == MustKeep) {
		const int which = combo();
		const Combo &v = combos().list[size_t(which)];
		for (int k = v.dice; k >= 1; --k)
			if (v.best[k])
				out.push_back(keep_move(which, k));
	}
}

void DiceGame::priors(const std::vector<Move> &moves, std::vector<float> &logits, const Profile &who) const {
	logits.assign(moves.size(), 0.0f);
	if (moves.size() < 2)
		return;
	const float heat = 1.0f / float(std::clamp(who.temperature, 0.3, 3.0));
	if (s.phase == Choose) {
		const float v = bank_logit(who) * heat;
		for (size_t i = 0; i < moves.size(); ++i)
			if (moves[i].type == Mt::Bank)
				logits[i] = v;
		return;
	}
	const Combo &v = combos().list[size_t(combo())];
	double top = -1e9;
	bool end = false;
	for (int k = 1; k <= v.dice; ++k)
		end = end || (v.best[k] && closing(s.turn_points + v.best[k]));
	std::vector<double> value(moves.size(), 0.0);
	for (size_t i = 0; i < moves.size(); ++i) {
		uint8_t c[6] = {};
		for (int j = 0; j < moves[i].n; ++j)
			++c[s.dice[moves[i].c[j]] - 1];
		const int points = s.turn_points + dice_keep_points(c);
		const int dice = moves[i].n == v.dice ? 6 : v.dice - moves[i].n;
		value[i] = worth(points, dice);
		if (end && !closing(points))
			value[i] = 0.5 * double(tables->win[tables->cell(s.score[s.cur])][tables->cell(best_other())]);
		top = std::max(top, value[i]);
	}
	for (size_t i = 0; i < moves.size(); ++i)
		logits[i] = std::max(-6.0f, float((value[i] - top) * (end ? 14.0 : 1.0 / 70.0))) * heat;
}

Move DiceGame::rollout_move(Rng &rng, const Profile &who) const {
	if (s.phase == MustRoll)
		return Move::of(Mt::Roll);
	if (s.phase == Choose) {
		const float v = bank_logit(who) + float(who.temperature) * float(rng.unit() - 0.5);
		return Move::of(v >= 0 && may_bank() ? Mt::Bank : Mt::Roll);
	}
	const int which = combo();
	const Combo &v = combos().list[size_t(which)];
	int pick = 0;
	int options = 0;
	for (int k = 1; k <= v.dice; ++k)
		if (v.best[k]) {
			pick = k;
			++options;
		}
	if (options > 1 && pick != v.dice) {
		double top = -1;
		const bool end = closing(s.turn_points + v.best[pick]);
		for (int k = 1; k <= v.dice; ++k) {
			if (!v.best[k])
				continue;
			const int points = s.turn_points + v.best[k];
			if (end && !closing(points))
				continue;
			const double w = worth(points, v.dice - k);
			if (w > top) {
				top = w;
				pick = k;
			}
		}
	}
	return keep_move(which, pick);
}

void DiceGame::determinize(int, Rng &rng) { s.rng = Rng(rng.next()); }

double DiceGame::expected_turn(bool opened) const { return double(tables->roll[opened][6][0]); }

double DiceGame::roll_value(int points, int dice) const { return double(tables->roll[s.opened[s.cur]][dice][std::min(points / UNIT, SPAN)]); }

double DiceGame::win_chance(int mine, int theirs) const { return double(tables->win[tables->cell(mine)][tables->cell(theirs)]); }

void DiceGame::utilities(double *out) const {
	double sum = 0;
	int top = s.score[0];
	for (int p = 1; p < np; ++p)
		top = std::max(top, s.score[p]);
	for (int p = 0; p < np; ++p) {
		if (s.finisher >= 0) {
			out[p] = s.score[p] == top ? 1.0 : 0.0;
		} else {
			out[p] = 1.0;
			for (int q = 0; q < np; ++q)
				if (q != p)
					out[p] *= p == s.cur ? win_chance(s.score[p], s.score[q]) : q == s.cur ? 1.0 - win_chance(s.score[q], s.score[p]) : 0.5 * (win_chance(s.score[p], s.score[q]) + 1.0 - win_chance(s.score[q], s.score[p]));
			out[p] = std::max(out[p], 1e-9);
		}
		sum += out[p];
	}
	for (int p = 0; p < np; ++p)
		out[p] /= sum;
}

void DiceGame::learn(Profiles &profiles) const {
	double won[MAX_PLAYERS];
	utilities(won);
	for (int p = 0; p < np; ++p) {
		Profile &v = profiles[size_t(p)];
		if (s.banked_n[p] > 0)
			Profile::blend(v.bank_at, double(s.banked_sum[p]) / double(s.banked_n[p]), std::min(0.5, 0.04 * double(s.banked_n[p])));
		v.hands += std::max(1.0, double(s.turns[p]) / 4.0);
		v.matches += 1;
		v.wins += won[p];
	}
}

void DiceGame::view(View &v) const {
	v = View();
	static const char *names[] = { "roll", "keep", "choose", "match_over" };
	v.phase = names[s.phase];
	v.turn = turn();
	v.dealer = s.cur;
	v.hand_no = 1;
	v.contract = target;
	v.leader = s.finisher;
	v.contract_text = s.sudden ? "sudden_death" : s.finisher >= 0 ? "final_round" : "";
	v.kept_points = s.kept_points;
	v.turn_points = s.turn_points + s.kept_points;
	v.hand_over = v.match_over = s.phase == Done;
	int top = s.score[0];
	for (int p = 1; p < np; ++p)
		top = std::max(top, s.score[p]);
	for (int p = 0; p < np; ++p) {
		v.scores.push_back(s.score[p]);
		v.hand_scores.push_back(s.score[p]);
		v.team.push_back(p);
		if (v.match_over && s.score[p] == top)
			v.winners.push_back(p);
	}
	v.dice.assign(s.dice, s.dice + 6);
	v.dice_state.assign(s.mark, s.mark + 6);
}

}
