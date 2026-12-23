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
				for (int seat = 0; seat < seats; ++seat) {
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
					if (w.turn != v.turn || w.phase != v.phase || w.scores != v.scores || w.hands.size() != v.hands.size() || (!v.hands.empty() && w.hands[size_t(seat)] != v.hands[size_t(seat)]))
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
			if (g->match_over())
				break;
			g->next_hand();
		}
		for (const Event &e : log)
			for (int seat = 0; seat < seats; ++seat) {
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
	auto g = make_game(kind, seats, options);
	g->start_match(1);
	for (int i = 0; i < 25 && !g->hand_over(); ++i)
		g->apply(g->rollout_move(noise, Profile()));
	Bytes base;
	g->snapshot(base);
	for (int i = 0; i < 6000; ++i) {
		Bytes b = base;
		for (int k = 0; k < 3; ++k)
			b[noise.below(uint32_t(b.size()))] = uint8_t(noise.next());
		auto c = make_game(kind, seats, options);
		if (c->restore(b.data(), b.size())) {
			View v;
			c->view(v);
			for (int type = 1; type <= int(Mt::Bank); ++type)
				for (int n = 0; n < 6; ++n) {
					Move m = Move::of(Mt(type), int(noise.below(30)));
					for (int j = 0; j < n; ++j)
						m.add(int(noise.below(256)));
					c->is_legal(m);
				}
		}
	}
	std::printf("%-13s seats=%d states=%ld largest=%zu bytes\n", kind.c_str(), seats, states, largest);
}

int main() {
	std::setvbuf(stdout, nullptr, _IOLBF, 0);
	check("blackbird", 4, {}, 40);
	check("blackbird", 4, { { "ruleset", 2 } }, 20);
	check("spades", 4, { { "blind_nil", 0 } }, 40);
	check("hearts", 4, {}, 40);
	check("euchre", 4, {}, 60);
	check("rummy", 2, {}, 40);
	check("rummy", 4, {}, 30);
	check("shanghai", 3, {}, 12);
	check("shanghai", 5, {}, 6);
	check("ten_thousand", 3, {}, 20);
	std::printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
	return failures ? 1 : 0;
}
