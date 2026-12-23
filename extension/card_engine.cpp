#include "card_engine.h"

#include <godot_cpp/core/class_db.hpp>

namespace godot {

namespace {

const char *MOVES[] = { "none", "bid", "pass", "blind_nil", "order", "name_suit", "discard", "give", "play", "draw_stock", "draw_discard", "meld", "lay_off", "buy", "decline", "keep", "roll", "bank" };
const char *EVENTS[] = { "hand_start", "deal", "turn_up", "bid", "pass", "trump", "take_nest", "give", "discard", "play", "trick", "draw_stock", "draw_discard", "meld", "lay_off", "buy", "reshuffle", "roll", "keep", "bust", "bank", "hand_end", "match_end", "note" };

PackedInt32Array ints(const std::vector<int> &v) {
	PackedInt32Array out;
	out.resize(int64_t(v.size()));
	for (size_t i = 0; i < v.size(); ++i)
		out.set(int64_t(i), v[i]);
	return out;
}

nf::Move to_move(const Dictionary &d) {
	nf::Move m;
	const String type = d.get("type", "none");
	for (size_t i = 0; i < sizeof(MOVES) / sizeof(MOVES[0]); ++i)
		if (type == MOVES[i])
			m.type = nf::Mt(i);
	m.a = uint8_t(int(d.get("a", 0)));
	const PackedInt32Array cards = d.get("cards", PackedInt32Array());
	for (int64_t i = 0; i < cards.size() && i < 16; ++i)
		m.add(cards[i]);
	if (m.type != nf::Mt::LayOff)
		m.sort();
	return m;
}

Dictionary from_move(const nf::Move &m) {
	Dictionary d;
	d["type"] = MOVES[int(m.type)];
	d["a"] = int(m.a);
	PackedInt32Array cards;
	for (int i = 0; i < m.n; ++i)
		cards.push_back(m.c[i]);
	d["cards"] = cards;
	return d;
}

}

CardEngine::~CardEngine() {
	join();
}

void CardEngine::join() {
	if (worker.joinable())
		worker.join();
	busy = false;
}

bool CardEngine::setup(const String &p_kind, int players, const Dictionary &options) {
	join();
	nf::Options o;
	const Array keys = options.keys();
	for (int64_t i = 0; i < keys.size(); ++i)
		o.push_back({ std::string(String(keys[i]).utf8().get_data()), int(options[keys[i]]) });
	kind = p_kind;
	seats = players;
	settings = options.duplicate();
	history.clear();
	events.clear();
	game = nf::make_game(std::string(kind.utf8().get_data()), players, o);
	if (!game)
		return false;
	game->log = &events;
	return true;
}

void CardEngine::start(int64_t p_seed) {
	ERR_FAIL_COND(!game);
	join();
	seed = p_seed;
	history.clear();
	game->start_match(uint64_t(seed));
}

void CardEngine::next_hand() {
	ERR_FAIL_COND(!game);
	join();
	Dictionary d;
	d["type"] = "next_hand";
	history.push_back(d);
	game->next_hand();
}

int CardEngine::turn() const { return game ? game->turn() : -1; }
bool CardEngine::hand_over() const { return game && game->hand_over(); }
bool CardEngine::match_over() const { return game && game->match_over(); }

bool CardEngine::is_legal(const Dictionary &move) const {
	return game && !game->hand_over() && game->is_legal(to_move(move));
}

bool CardEngine::play(const Dictionary &move) {
	if (!game || game->hand_over())
		return false;
	join();
	const nf::Move m = to_move(move);
	if (!game->is_legal(m))
		return false;
	history.push_back(from_move(m));
	game->apply(m);
	if (game->hand_over())
		game->learn(profiles);
	return true;
}

Array CardEngine::take_events() {
	Array out;
	for (const nf::Event &e : events) {
		Dictionary d;
		d["type"] = EVENTS[int(e.type)];
		d["player"] = e.player;
		d["a"] = e.a;
		d["b"] = e.b;
		d["cards"] = ints(e.cards);
		d["text"] = String::utf8(e.text.c_str());
		out.push_back(d);
	}
	events.clear();
	return out;
}

Dictionary CardEngine::view() const {
	Dictionary d;
	if (!game)
		return d;
	nf::View v;
	game->view(v);
	d["phase"] = String::utf8(v.phase.c_str());
	d["turn"] = v.turn;
	d["dealer"] = v.dealer;
	d["trump"] = v.trump;
	d["contract"] = v.contract;
	d["contract_player"] = v.contract_player;
	d["contract_text"] = String::utf8(v.contract_text.c_str());
	d["alone"] = v.alone;
	d["hand_no"] = v.hand_no;
	d["up_card"] = v.up_card;
	d["stock"] = v.stock;
	d["leader"] = v.leader;
	d["kept_points"] = v.kept_points;
	d["turn_points"] = v.turn_points;
	d["hand_over"] = v.hand_over;
	d["match_over"] = v.match_over;
	d["broken"] = v.broken;
	d["winners"] = ints(v.winners);
	d["scores"] = ints(v.scores);
	d["hand_scores"] = ints(v.hand_scores);
	d["bids"] = ints(v.bids);
	d["tricks"] = ints(v.tricks);
	d["bags"] = ints(v.bags);
	d["buys_left"] = ints(v.buys_left);
	d["team"] = ints(v.team);
	d["discards"] = ints(v.discards);
	d["nest"] = ints(v.nest);
	d["dice"] = ints(v.dice);
	d["dice_state"] = ints(v.dice_state);
	Array hands;
	for (const auto &h : v.hands)
		hands.push_back(ints(h));
	d["hands"] = hands;
	Array trick;
	for (const auto &t : v.trick) {
		Dictionary e;
		e["player"] = t.first;
		e["card"] = t.second;
		trick.push_back(e);
	}
	d["trick"] = trick;
	Array melds;
	for (const auto &m : v.melds) {
		Dictionary e;
		e["owner"] = m.owner;
		e["run"] = m.run;
		e["cards"] = ints(m.cards);
		melds.push_back(e);
	}
	d["melds"] = melds;
	return d;
}

Array CardEngine::candidates() const {
	Array out;
	if (!game || game->hand_over())
		return out;
	std::vector<nf::Move> moves;
	game->candidates(moves);
	for (const nf::Move &m : moves)
		out.push_back(from_move(m));
	return out;
}

#define PROFILE_FIELDS(X) \
	X(hands) \
	X(bid_bias) \
	X(bid_spread) \
	X(temperature) \
	X(aggression) \
	X(nil_rate) \
	X(moon_rate) \
	X(trump_lead) \
	X(pickup_rate) \
	X(hold_rate) \
	X(bank_at) \
	X(wins) \
	X(matches)

void CardEngine::set_profile(int seat, const Dictionary &d) {
	ERR_FAIL_INDEX(seat, nf::MAX_PLAYERS);
	join();
	nf::Profile p;
#define X(f) \
	if (d.has(#f)) \
		p.f = double(d[#f]);
	PROFILE_FIELDS(X)
#undef X
	profiles[size_t(seat)] = p;
}

Dictionary CardEngine::get_profile(int seat) const {
	Dictionary d;
	ERR_FAIL_INDEX_V(seat, nf::MAX_PLAYERS, d);
	const nf::Profile &p = profiles[size_t(seat)];
#define X(f) d[#f] = p.f;
	PROFILE_FIELDS(X)
#undef X
	return d;
}

bool CardEngine::think(int level) {
	if (!game || game->hand_over() || busy)
		return false;
	join();
	busy = true;
	has_thought = true;
	std::shared_ptr<nf::Game> copy = game->clone();
	nf::SearchConfig config = nf::difficulty_config(level);
	config.seed = uint64_t(seed) * 1000003ull + ++think_count;
	const nf::Profiles known = profiles;
	worker = std::thread([this, copy, config, known]() {
		answer = nf::choose_move(*copy, known, config, &stats);
		busy = false;
	});
	return true;
}

bool CardEngine::thinking() const { return busy; }

Dictionary CardEngine::thought() {
	Dictionary d;
	if (busy || !has_thought)
		return d;
	join();
	has_thought = false;
	d = from_move(answer);
	d["simulations"] = stats.iterations;
	d["seconds"] = stats.seconds;
	Array lines;
	for (size_t i = 0; i < stats.lines.size() && i < 5; ++i) {
		Dictionary l = from_move(stats.lines[i].move);
		l["visits"] = stats.lines[i].visits;
		l["value"] = stats.lines[i].value;
		lines.push_back(l);
	}
	d["lines"] = lines;
	return d;
}

Dictionary CardEngine::save_state() const {
	Dictionary d;
	d["kind"] = kind;
	d["players"] = seats;
	d["options"] = settings;
	d["seed"] = String::num_int64(seed);
	d["history"] = history.duplicate(true);
	return d;
}

bool CardEngine::load_state(const Dictionary &state) {
	if (!setup(state.get("kind", ""), int(state.get("players", 4)), state.get("options", Dictionary())))
		return false;
	start(String(state.get("seed", "1")).to_int());
	const Array moves = state.get("history", Array());
	for (int64_t i = 0; i < moves.size(); ++i) {
		const Dictionary d = moves[i];
		if (String(d.get("type", "")) == "next_hand") {
			next_hand();
			continue;
		}
		const nf::Move m = to_move(d);
		if (game->hand_over() || !game->is_legal(m))
			return false;
		history.push_back(from_move(m));
		game->apply(m);
	}
	events.clear();
	return true;
}

void CardEngine::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "kind", "players", "options"), &CardEngine::setup);
	ClassDB::bind_method(D_METHOD("start", "seed"), &CardEngine::start);
	ClassDB::bind_method(D_METHOD("next_hand"), &CardEngine::next_hand);
	ClassDB::bind_method(D_METHOD("turn"), &CardEngine::turn);
	ClassDB::bind_method(D_METHOD("hand_over"), &CardEngine::hand_over);
	ClassDB::bind_method(D_METHOD("match_over"), &CardEngine::match_over);
	ClassDB::bind_method(D_METHOD("is_legal", "move"), &CardEngine::is_legal);
	ClassDB::bind_method(D_METHOD("play", "move"), &CardEngine::play);
	ClassDB::bind_method(D_METHOD("take_events"), &CardEngine::take_events);
	ClassDB::bind_method(D_METHOD("view"), &CardEngine::view);
	ClassDB::bind_method(D_METHOD("candidates"), &CardEngine::candidates);
	ClassDB::bind_method(D_METHOD("set_profile", "seat", "profile"), &CardEngine::set_profile);
	ClassDB::bind_method(D_METHOD("get_profile", "seat"), &CardEngine::get_profile);
	ClassDB::bind_method(D_METHOD("think", "level"), &CardEngine::think);
	ClassDB::bind_method(D_METHOD("thinking"), &CardEngine::thinking);
	ClassDB::bind_method(D_METHOD("thought"), &CardEngine::thought);
	ClassDB::bind_method(D_METHOD("save_state"), &CardEngine::save_state);
	ClassDB::bind_method(D_METHOD("load_state", "state"), &CardEngine::load_state);
}

}
