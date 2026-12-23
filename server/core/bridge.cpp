#include "../../core/src/search.h"

#include <emscripten/emscripten.h>
#include <cstdlib>
#include <string>

using namespace nf;

namespace {

std::unique_ptr<Game> game;
std::vector<Event> events;
std::vector<uint8_t> bytes;
std::string text;
uint8_t inbox[65536];
Move answer;

uint64_t join(uint32_t low, uint32_t high) { return uint64_t(high) << 32 | low; }

template <class T>
void list(const char *name, const std::vector<T> &v) {
	text += ",\"";
	text += name;
	text += "\":[";
	for (size_t i = 0; i < v.size(); ++i) {
		if (i)
			text += ',';
		text += std::to_string(v[i]);
	}
	text += ']';
}

void number(const char *name, int v) {
	text += ",\"";
	text += name;
	text += "\":" + std::to_string(v);
}

}

extern "C" {

EMSCRIPTEN_KEEPALIVE uint8_t *nf_inbox() { return inbox; }
EMSCRIPTEN_KEEPALIVE const uint8_t *nf_bytes() { return bytes.data(); }
EMSCRIPTEN_KEEPALIVE const char *nf_text() { return text.data(); }

EMSCRIPTEN_KEEPALIVE int nf_setup(int kind_size, int options_size, int seats) {
	const std::string kind(reinterpret_cast<char *>(inbox), size_t(kind_size));
	const std::string raw(reinterpret_cast<char *>(inbox) + kind_size, size_t(options_size));
	Options options;
	size_t at = 0;
	while (at < raw.size()) {
		size_t end = raw.find(';', at);
		if (end == std::string::npos)
			end = raw.size();
		const size_t eq = raw.find('=', at);
		if (eq < end)
			options.push_back({ raw.substr(at, eq - at), std::atoi(raw.c_str() + eq + 1) });
		at = end + 1;
	}
	events.clear();
	game = make_game(kind, seats, options);
	if (!game)
		return 0;
	game->log = &events;
	return game->players();
}

EMSCRIPTEN_KEEPALIVE void nf_start(uint32_t low, uint32_t high) { game->start_match(join(low, high)); }
EMSCRIPTEN_KEEPALIVE void nf_reseed(uint32_t low, uint32_t high) { game->reseed(join(low, high)); }
EMSCRIPTEN_KEEPALIVE void nf_next_hand() { game->next_hand(); }
EMSCRIPTEN_KEEPALIVE int nf_turn() { return game->turn(); }
EMSCRIPTEN_KEEPALIVE int nf_over() { return game->match_over() ? 2 : game->hand_over() ? 1 : 0; }

EMSCRIPTEN_KEEPALIVE int nf_play(int type, int a, int count) {
	if (type <= 0 || type > int(Mt::Bank) || a < 0 || a > 255 || count < 0 || count > 16 || game->hand_over())
		return 0;
	Move m = Move::of(Mt(type), a);
	for (int i = 0; i < count; ++i)
		m.add(inbox[i]);
	if (m.type != Mt::LayOff)
		m.sort();
	if (!game->is_legal(m))
		return 0;
	game->apply(m);
	return 1;
}

EMSCRIPTEN_KEEPALIVE int nf_save() {
	game->snapshot(bytes);
	return int(bytes.size());
}

EMSCRIPTEN_KEEPALIVE int nf_load(int size) { return game->restore(inbox, size_t(size)); }

EMSCRIPTEN_KEEPALIVE int nf_seat_state(int seat, uint32_t low, uint32_t high) {
	auto copy = game->clone();
	Rng rng(join(low, high));
	copy->conceal(seat, rng);
	copy->snapshot(bytes);
	return int(bytes.size());
}

EMSCRIPTEN_KEEPALIVE int nf_seat_events(int seat) {
	text = "[";
	for (size_t i = 0; i < events.size(); ++i) {
		Event e = events[i];
		game->conceal(seat, e);
		if (i)
			text += ',';
		text += "{\"t\":" + std::to_string(int(e.type));
		number("p", e.player);
		number("a", e.a);
		number("b", e.b);
		list("c", e.cards);
		if (!e.text.empty())
			text += ",\"n\":\"" + e.text + "\"";
		text += '}';
	}
	text += ']';
	return int(text.size());
}

EMSCRIPTEN_KEEPALIVE void nf_clear_events() { events.clear(); }

EMSCRIPTEN_KEEPALIVE int nf_summary() {
	View v;
	game->view(v);
	text = "{\"phase\":\"" + v.phase + "\"";
	number("turn", v.turn);
	number("hand", v.hand_no);
	number("over", nf_over());
	list("scores", v.scores);
	list("winners", v.winners);
	list("team", v.team);
	text += '}';
	return int(text.size());
}

EMSCRIPTEN_KEEPALIVE int nf_think(int iterations, uint32_t low, uint32_t high) {
	SearchConfig c = difficulty_config(2);
	c.threads = 1;
	c.seconds = 1e6;
	c.max_iterations = iterations;
	c.deals = std::min(48, std::max(8, iterations / 8));
	c.seed = join(low, high);
	answer = choose_move(*game, Profiles(), c);
	for (int i = 0; i < answer.n; ++i)
		inbox[i] = answer.c[i];
	return int(answer.type) | int(answer.a) << 8 | int(answer.n) << 16;
}

}
