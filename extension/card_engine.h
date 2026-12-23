#pragma once
#include "../core/src/game.h"
#include "../core/src/search.h"

#include <atomic>
#include <thread>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>

namespace godot {

class CardEngine : public RefCounted {
	GDCLASS(CardEngine, RefCounted)

public:
	~CardEngine();

	bool setup(const String &kind, int players, const Dictionary &options);
	void start(int64_t seed);
	void next_hand();
	int turn() const;
	bool hand_over() const;
	bool match_over() const;
	bool is_legal(const Dictionary &move) const;
	bool play(const Dictionary &move);
	Array take_events();
	Dictionary view() const;
	Array candidates() const;
	void set_profile(int seat, const Dictionary &profile);
	Dictionary get_profile(int seat) const;
	bool think(int level);
	bool thinking() const;
	Dictionary thought();
	Dictionary save_state() const;
	bool load_state(const Dictionary &state);
	bool load_seat(const PackedByteArray &state, int seat);
	Array read_events(const Array &raw) const;

protected:
	static void _bind_methods();

private:
	std::unique_ptr<nf::Game> game;
	std::vector<nf::Event> events;
	nf::Profiles profiles;
	String kind;
	int seats = 4;
	int home = 0;
	Dictionary settings;
	int64_t seed = 0;
	Array history;
	std::thread worker;
	std::atomic<bool> busy{ false };
	std::atomic<bool> stop{ false };
	bool has_thought = false;
	nf::Move answer;
	nf::SearchStats stats;
	uint64_t think_count = 0;

	void join();
	int local(int player) const;
	int local_team(int team) const;
	PackedInt32Array turned(const std::vector<int> &v) const;
	PackedInt32Array placed(const std::vector<int> &players) const;
	Dictionary tell(const nf::Event &e) const;
};

}
