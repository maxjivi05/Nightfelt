#pragma once
#include "voice_engine.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>

namespace godot {

class VoiceCodec : public RefCounted {
	GDCLASS(VoiceCodec, RefCounted)

public:
	static bool use_voice_session(bool on);
	void set_rate(int rate);
	void set_wary(bool value);
	void feed(const PackedVector2Array &mic, const PackedVector2Array &speaker);
	void finish();
	void reset();
	TypedArray<PackedByteArray> take_packets();
	bool is_speaking() const;
	float get_level() const;
	bool push(int seat, const PackedByteArray &packet);
	PackedVector2Array pull(int seat);
	bool is_talking(int seat) const;
	void forget(int seat);

protected:
	static void _bind_methods();

private:
	nf::VoiceSender sender;
	std::array<std::unique_ptr<nf::VoiceReceiver>, nf::VOICE_SEATS> receivers;
	std::vector<float> near, far;

	nf::VoiceReceiver *receiver(int seat) const;
};

}
