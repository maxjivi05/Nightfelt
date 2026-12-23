#include "card_engine.h"

#include <algorithm>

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
	stop = true;
	if (worker.joinable())
		worker.join();
	stop = false;
	busy = false;
}

int CardEngine::local(int player) const {
	return player < 0 || !home ? player : (player - home + seats) % seats;
}

int CardEngine::local_team(int team) const {
	if (team < 0 || !home)
		return team;
	for (int i = 0; i < seats; ++i)
		if (game->team_of((i + home) % seats) == team)
			return i;
	return team;
}

PackedInt32Array CardEngine::turned(const std::vector<int> &v) const {
	PackedInt32Array out = ints(v);
	if (home && int(v.size()) == seats)
		for (int i = 0; i < seats; ++i)
			out.set(i, v[size_t((i + home) % seats)]);
	return out;
}

PackedInt32Array CardEngine::placed(const std::vector<int> &players) const {
	std::vector<int> out;
	for (int p : players)
		out.push_back(local(p));
	if (home)
		std::sort(out.begin(), out.end());
	return ints(out);
}

Dictionary CardEngine::tell(const nf::Event &e) const {
	int player = local(e.player);
	int a = e.a;
	PackedInt32Array cards = ints(e.cards);
	switch (e.type) {
		case nf::Ev::Give:
			a = local(a);
			break;
		case nf::Ev::HandEnd:
			player = local_team(e.player);
			a = local(a);
			break;
		case nf::Ev::MatchEnd:
			player = local_team(e.player);
			if (!e.cards.empty()) {
				a = local(a);
				cards = placed(e.cards);
			}
			break;
		case nf::Ev::Note:
			if (e.text == "sudden_death") {
				a = 0;
				for (int p = 0; p < seats; ++p)
					if (e.a >> p & 1)
						a |= 1 << local(p);
			}
			break;
		default:
			break;
	}
	Dictionary d;
	d["type"] = EVENTS[int(e.type)];
	d["player"] = player;
	d["a"] = a;
	d["b"] = e.b;
	d["cards"] = cards;
	d["text"] = String::utf8(e.text.c_str());
	return d;
}

bool CardEngine::setup(const String &p_kind, int players, const Dictionary &options) {
	join();
	nf::Options o;
	const Array keys = options.keys();
	for (int64_t i = 0; i < keys.size(); ++i)
		o.push_back({ std::string(String(keys[i]).utf8().get_data()), int(options[keys[i]]) });
	kind = p_kind;
	seats = players;
	home = 0;
	settings = options.duplicate();
	history.clear();
	events.clear();
	game = nf::make_game(std::string(kind.utf8().get_data()), players, o);
	if (!game)
		return false;
	seats = game->players();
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

int CardEngine::turn() const { return game ? local(game->turn()) : -1; }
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
	for (const nf::Event &e : events)
		out.push_back(tell(e));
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
	d["turn"] = local(v.turn);
	d["dealer"] = local(v.dealer);
	d["trump"] = v.trump;
	d["contract"] = v.contract;
	d["contract_player"] = local(v.contract_player);
	d["contract_text"] = String::utf8(v.contract_text.c_str());
	d["alone"] = local(v.alone);
	d["hand_no"] = v.hand_no;
	d["up_card"] = v.up_card;
	d["stock"] = v.stock;
	d["leader"] = local(v.leader);
	d["kept_points"] = v.kept_points;
	d["turn_points"] = v.turn_points;
	d["hand_over"] = v.hand_over;
	d["match_over"] = v.match_over;
	d["broken"] = v.broken;
	d["winners"] = placed(v.winners);
	d["scores"] = turned(v.scores);
	d["hand_scores"] = turned(v.hand_scores);
	d["bids"] = turned(v.bids);
	d["tricks"] = turned(v.tricks);
	d["bags"] = turned(v.bags);
	d["buys_left"] = turned(v.buys_left);
	for (int &t : v.team)
		t = local_team(t);
	d["team"] = turned(v.team);
	d["discards"] = ints(v.discards);
	d["nest"] = ints(v.nest);
	d["dice"] = ints(v.dice);
	d["dice_state"] = ints(v.dice_state);
	Array hands;
	for (size_t i = 0; i < v.hands.size(); ++i)
		hands.push_back(ints(v.hands[(i + size_t(home)) % v.hands.size()]));
	d["hands"] = hands;
	Array trick;
	for (const auto &t : v.trick) {
		Dictionary e;
		e["player"] = local(t.first);
		e["card"] = t.second;
		trick.push_back(e);
	}
	d["trick"] = trick;
	Array melds;
	for (const auto &m : v.melds) {
		Dictionary e;
		e["owner"] = local(m.owner);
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
	config.stop = &stop;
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

bool CardEngine::load_seat(const PackedByteArray &state, int seat) {
	if (!game || seat < 0 || seat >= seats)
		return false;
	join();
	if (!game->restore(state.ptr(), size_t(state.size())))
		return false;
	home = seat;
	events.clear();
	return true;
}

Array CardEngine::read_events(const Array &raw) const {
	Array out;
	if (!game)
		return out;
	for (int64_t i = 0; i < raw.size(); ++i) {
		const Dictionary d = raw[i];
		const int type = d.get("t", -1);
		const int player = d.get("p", -1);
		if (type < 0 || type >= int(sizeof(EVENTS) / sizeof(EVENTS[0])) || player < -1 || player >= seats)
			continue;
		nf::Event e{ nf::Ev(type), player, d.get("a", 0), d.get("b", 0), {}, std::string(String(d.get("n", "")).utf8().get_data()) };
		const Array cards = d.get("c", Array());
		for (int64_t k = 0; k < cards.size(); ++k)
			e.cards.push_back(cards[k]);
		out.push_back(tell(e));
	}
	return out;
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
	ClassDB::bind_method(D_METHOD("load_seat", "state", "seat"), &CardEngine::load_seat);
	ClassDB::bind_method(D_METHOD("read_events", "raw"), &CardEngine::read_events);
}

}
