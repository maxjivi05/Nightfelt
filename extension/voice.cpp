#include "voice.h"
#include "session.h"

#include <godot_cpp/core/class_db.hpp>

namespace godot {

nf::VoiceReceiver *VoiceCodec::receiver(int seat) const {
	return seat >= 0 && seat < nf::VOICE_SEATS ? receivers[size_t(seat)].get() : nullptr;
}

void VoiceCodec::set_rate(int rate) {
	sender.set_rate(rate);
}

void VoiceCodec::set_wary(bool value) {
	sender.set_wary(value);
}

void VoiceCodec::feed(const PackedVector2Array &mic, const PackedVector2Array &speaker) {
	const size_t count = size_t(mic.size());
	if (!count)
		return;
	near.resize(count);
	far.assign(count, 0.0f);
	const Vector2 *a = mic.ptr();
	for (size_t i = 0; i < count; ++i)
		near[i] = float((a[i].x + a[i].y) * 0.5);
	const Vector2 *b = speaker.ptr();
	const size_t heard = std::min(count, size_t(speaker.size()));
	for (size_t i = 0; i < heard; ++i)
		far[i] = float((b[i].x + b[i].y) * 0.5);
	sender.feed(near.data(), far.data(), count);
}

void VoiceCodec::finish() {
	sender.finish();
}

void VoiceCodec::reset() {
	sender.reset();
}

TypedArray<PackedByteArray> VoiceCodec::take_packets() {
	TypedArray<PackedByteArray> out;
	for (const nf::VoicePacket &p : sender.take()) {
		PackedByteArray bytes;
		bytes.resize(int64_t(p.size()));
		std::copy(p.begin(), p.end(), bytes.ptrw());
		out.push_back(bytes);
	}
	return out;
}

bool VoiceCodec::is_speaking() const {
	return sender.speaking();
}

float VoiceCodec::get_level() const {
	return sender.level();
}

bool VoiceCodec::push(int seat, const PackedByteArray &packet) {
	if (seat < 0 || seat >= nf::VOICE_SEATS)
		return false;
	auto &r = receivers[size_t(seat)];
	if (!r)
		r = std::make_unique<nf::VoiceReceiver>();
	return r->push(packet.ptr(), size_t(packet.size()));
}

PackedVector2Array VoiceCodec::pull(int seat) {
	PackedVector2Array out;
	nf::VoiceReceiver *r = receiver(seat);
	nf::VoiceFrame f;
	if (!r || !r->pull(f))
		return out;
	out.resize(nf::VOICE_FRAME);
	Vector2 *to = out.ptrw();
	for (float v : f)
		*to++ = Vector2(v, v);
	return out;
}

bool VoiceCodec::is_talking(int seat) const {
	const nf::VoiceReceiver *r = receiver(seat);
	return r && r->talking();
}

void VoiceCodec::forget(int seat) {
	if (receiver(seat))
		receivers[size_t(seat)].reset();
}

bool VoiceCodec::use_voice_session(bool on) {
	return nf::use_voice_session(on);
}

void VoiceCodec::_bind_methods() {
	ClassDB::bind_static_method("VoiceCodec", D_METHOD("use_voice_session", "on"), &VoiceCodec::use_voice_session);
	ClassDB::bind_method(D_METHOD("set_rate", "rate"), &VoiceCodec::set_rate);
	ClassDB::bind_method(D_METHOD("set_wary", "value"), &VoiceCodec::set_wary);
	ClassDB::bind_method(D_METHOD("feed", "mic", "speaker"), &VoiceCodec::feed);
	ClassDB::bind_method(D_METHOD("finish"), &VoiceCodec::finish);
	ClassDB::bind_method(D_METHOD("reset"), &VoiceCodec::reset);
	ClassDB::bind_method(D_METHOD("take_packets"), &VoiceCodec::take_packets);
	ClassDB::bind_method(D_METHOD("is_speaking"), &VoiceCodec::is_speaking);
	ClassDB::bind_method(D_METHOD("get_level"), &VoiceCodec::get_level);
	ClassDB::bind_method(D_METHOD("push", "seat", "packet"), &VoiceCodec::push);
	ClassDB::bind_method(D_METHOD("pull", "seat"), &VoiceCodec::pull);
	ClassDB::bind_method(D_METHOD("is_talking", "seat"), &VoiceCodec::is_talking);
	ClassDB::bind_method(D_METHOD("forget", "seat"), &VoiceCodec::forget);
}

}
