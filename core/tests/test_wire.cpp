#include "wire.h"
#include <cstdio>
#include <cstdlib>
#include <map>

using namespace nf;

static int failures = 0;

static void fail(const std::string &kind, const char *what, const std::string &phase, int seat) {
	if (++failures <= 25)
		std::printf("FAILED %s: %s (phase %s, seat %d)\n", kind.c_str(), what, phase.c_str(), seat);
}

static Bytes secret_view(const Game &g, int seat, uint64_t seed) {
	auto c = g.clone();
	Rng rng(seed);
	c->conceal(seat, rng);
	Bytes out;
	c->snapshot(out);
	return out;
}

static long play_on(const std::string &kind, Game &g, Rng &rng) {
	long moves = 0;
	std::vector<Move> open;
	std::vector<float> logits;
	View v;
	for (int hands = 0; hands < 2; ++hands) {
		int guard = 0;
		while (!g.hand_over()) {
			g.view(v);
			for (int i = 0; i < 6; ++i) {
				Move m = Move::of(Mt(1 + rng.below(uint32_t(Mt::Bank))), int(rng.below(30)));
				for (int j = int(rng.below(6)); j > 0; --j)
					m.add(int(rng.below(256)));
				g.is_legal(m);
			}
			g.candidates(open);
			if (open.empty()) {
				fail(kind, "accepted snapshot has no move", v.phase, g.turn());
				return moves;
			}
			g.priors(open, logits, Profile());
			if (!rng.below(12)) {
				auto guess = g.clone();
				guess->determinize(g.turn(), rng);
				guess->log_likelihood(g.turn(), Profiles());
			}
			const Move m = rng.below(3) ? g.rollout_move(rng, Profile()) : open[rng.below(uint32_t(open.size()))];
			if (!g.is_legal(m)) {
				fail(kind, "accepted snapshot leads to an illegal move", v.phase, g.turn());
				return moves;
			}
			g.apply(m);
			++moves;
			if (++guard > 20000) {
				fail(kind, "accepted snapshot never ends", v.phase, g.turn());
				return moves;
			}
		}
		double out[MAX_PLAYERS] = {};
		g.utilities(out);
		Profiles known;
		g.learn(known);
		g.view(v);
		if (g.match_over())
			break;
		g.next_hand();
	}
	return moves;
}

static void check(const std::string &kind, int seats, const Options &options, int matches) {
	long states = 0;
	size_t largest = 0;
	for (int m = 0; m < matches; ++m) {
		auto g = make_game(kind, seats, options);
		std::vector<Event> log;
		g->log = &log;
		g->start_match(uint64_t(m) * 131 + 7);
		Rng rng(uint64_t(m) + 5);
		int hands = 0;
		while (hands < 4) {
			while (!g->hand_over()) {
				View v;
				g->view(v);
				const int turn = g->turn();
				Bytes plain;
				g->snapshot(plain);
				largest = std::max(largest, plain.size());
				auto copy = make_game(kind, seats, options);
				Bytes again;
				if (!copy->restore(plain.data(), plain.size()))
					fail(kind, "restore refused a snapshot", v.phase, -1);
				copy->snapshot(again);
				if (again != plain)
					fail(kind, "round trip changed the state", v.phase, -1);
				if (!plain.empty() && copy->restore(plain.data(), plain.size() - 1))
					fail(kind, "restore accepted a short snapshot", v.phase, -1);
				for (int seat = -1; seat < seats; ++seat) {
					const uint64_t seed = rng.next();
					const Bytes a = secret_view(*g, seat, seed);
					auto other = g->clone();
					Rng twist(rng.next());
					other->determinize(seat, twist);
					if (secret_view(*other, seat, seed) != a)
						fail(kind, "a hidden difference reached the seat", v.phase, seat);
					auto mine = make_game(kind, seats, options);
					if (!mine->restore(a.data(), a.size())) {
						fail(kind, "seat could not load its view", v.phase, seat);
						continue;
					}
					View w;
					mine->view(w);
					if (w.turn != v.turn || w.phase != v.phase || w.scores != v.scores || w.hands.size() != v.hands.size() || (seat >= 0 && !v.hands.empty() && w.hands[size_t(seat)] != v.hands[size_t(seat)]))
						fail(kind, "seat sees a different table", v.phase, seat);
					for (size_t p = 0; p < v.hands.size(); ++p)
						if (w.hands[p].size() != v.hands[p].size())
							fail(kind, "hand sizes differ", v.phase, seat);
					if (seat == turn) {
						std::vector<Move> truth;
						std::vector<Move> seen;
						g->candidates(truth);
						mine->candidates(seen);
						for (const Move &x : truth)
							if (!mine->is_legal(x))
								fail(kind, "legal move refused on the phone", v.phase, seat);
						for (const Move &x : seen)
							if (!g->is_legal(x))
								fail(kind, "phone offers an illegal move", v.phase, seat);
					}
				}
				++states;
				g->reseed(rng.next());
				g->apply(g->rollout_move(rng, Profile()));
			}
			++hands;
			Bytes end;
			g->snapshot(end);
			if (!make_game(kind, seats, options)->restore(end.data(), end.size()))
				fail(kind, "restore refused a finished hand", "done", -1);
			for (int seat = -1; seat < seats; ++seat) {
				const Bytes seen = secret_view(*g, seat, rng.next());
				if (!make_game(kind, seats, options)->restore(seen.data(), seen.size()))
					fail(kind, "seat could not load a finished hand", "done", seat);
			}
			if (g->match_over())
				break;
			g->next_hand();
		}
		for (const Event &e : log)
			for (int seat = -1; seat < seats; ++seat) {
				Event h = e;
				g->conceal(seat, h);
				const bool open = h.cards == e.cards;
				const bool secret = e.type == Ev::Deal || e.type == Ev::Give || (e.type == Ev::DrawStock) || (e.type == Ev::Discard && (kind == "blackbird" || kind == "euchre")) || (e.type == Ev::TakeNest && kind == "blackbird");
				const bool mine = e.player == seat || (e.type == Ev::Give && e.a == seat);
				if (secret && !mine && open && !e.cards.empty())
					fail(kind, "event shows hidden cards", std::to_string(int(e.type)), seat);
				if ((mine || (!secret && e.type != Ev::Buy)) && !open)
					fail(kind, "event hides public cards", std::to_string(int(e.type)), seat);
			}
	}
	Rng noise(3);
	long tried = 0;
	long taken = 0;
	long applied = 0;
	for (int round = 0; round < 60; ++round) {
		auto g = make_game(kind, seats, options);
		g->start_match(uint64_t(round) + 1);
		for (int i = int(noise.below(90)); i > 0; --i) {
			if (g->match_over())
				break;
			if (g->hand_over())
				g->next_hand();
			else
				g->apply(g->rollout_move(noise, Profile()));
		}
		Bytes base;
		g->snapshot(base);
		if (round % 2)
			base = secret_view(*g, int(noise.below(uint32_t(seats))), noise.next());
		for (int i = 0; i < 150; ++i) {
			Bytes b = base;
			const uint32_t size = uint32_t(b.size());
			for (int k = 1 + int(noise.below(3)); k > 0; --k) {
				uint8_t &x = b[noise.below(size)];
				switch (noise.below(4)) {
					case 0:
						x = uint8_t(noise.next());
						break;
					case 1:
						x = uint8_t(noise.below(60));
						break;
					case 2:
						x = uint8_t(x + (noise.below(2) ? 1 : -1));
						break;
					default:
						std::swap(x, b[noise.below(size)]);
				}
			}
			++tried;
			auto c = make_game(kind, seats, options);
			if (!c->restore(b.data(), b.size()))
				continue;
			++taken;
			applied += play_on(kind, *c, noise);
		}
	}
	if (!taken || !applied)
		fail(kind, "no corrupted snapshot was playable", "", -1);
	std::printf("%-13s corrupted=%ld accepted=%ld moves after=%ld\n", kind.c_str(), tried, taken, applied);
	std::printf("%-13s seats=%d states=%ld largest=%zu bytes\n", kind.c_str(), seats, states, largest);
}

int main() {
	std::setvbuf(stdout, nullptr, _IOLBF, 0);
	check("blackbird", 4, {}, 40);
	check("blackbird", 4, { { "ruleset", 2 } }, 20);
	check("spades", 4, { { "blind_nil", 0 } }, 40);
	check("spades", 4, { { "target", 1000 } }, 20);
	check("hearts", 4, {}, 40);
	check("euchre", 4, {}, 60);
	check("rummy", 2, {}, 40);
	check("rummy", 4, {}, 30);
	check("shanghai", 3, {}, 12);
	check("shanghai", 5, {}, 6);
	check("hearts", 4, { { "jack_diamonds", 1 }, { "moon", 1 } }, 20);
	check("euchre", 4, { { "stick_dealer", 0 } }, 40);
	check("blackbird", 4, { { "ruleset", 1 } }, 20);
	check("spades", 4, { { "bags", 0 } }, 20);
	check("rummy", 3, { { "reshuffle", 1 } }, 20);
	check("shanghai", 4, { { "buys", 6 }, { "buy_penalty", 3 } }, 6);
	check("ten_thousand", 3, {}, 20);
	check("ten_thousand", 2, { { "three_farkles", 1 }, { "opening", 0 }, { "target", 1000 } }, 30);
	std::printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
	return failures ? 1 : 0;
}
