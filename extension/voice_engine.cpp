#include "voice_engine.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <random>

#include <opus.h>

namespace nf {

namespace {

constexpr uint8_t VERSION = 0x50;
constexpr uint8_t VERSION_MASK = 0xf0;
constexpr uint8_t FIRST = 1;
constexpr uint8_t LAST = 2;
constexpr uint8_t FLAGS = FIRST | LAST;
constexpr int PHASES = 256;
constexpr int BITRATE = 20000;
constexpr int EXPECTED_LOSS = 10;
constexpr int HANGOVER = 18;
constexpr int WARY_RUN = 6;
constexpr int WARY_REST = 25;
constexpr size_t LEAD = 3;
constexpr int WINDOW = 16;
constexpr int STALE = 50;
constexpr int PATIENCE = 6;
constexpr int SHORTEST = 7;
constexpr int LONGEST = 14;
constexpr int DEEPEST = 5;
constexpr float QUIETEST = 0.0025f;
constexpr float OPEN_RATIO = 3.2f;
constexpr float STAY_RATIO = 1.9f;
constexpr float SPEECH_TARGET = 0.1f;
constexpr float PEAK = 0.85f;
constexpr float VOICING = 0.5f;
constexpr float WARY_VOICING = 0.6f;
constexpr double PI = 3.14159265358979323846;

float clean(float v) {
	return std::isfinite(v) ? std::clamp(v, -1.0f, 1.0f) : 0.0f;
}

float rms(const float *v, size_t n) {
	float sum = 0;
	for (size_t i = 0; i < n; ++i)
		sum += v[i] * v[i];
	return std::sqrt(sum / float(n));
}

float voicing(const float *v) {
	constexpr int down = 6, size = VOICE_FRAME / down;
	float x[size];
	for (int i = 0; i < size; ++i) {
		float sum = 0;
		for (int j = 0; j < down; ++j)
			sum += v[i * down + j];
		x[i] = sum;
	}
	float best = 0;
	for (int lag = 20; lag <= 100; ++lag) {
		float cross = 0, a = 1e-9f, b = 1e-9f;
		for (int i = lag; i < size; ++i) {
			cross += x[i] * x[i - lag];
			a += x[i] * x[i];
			b += x[i - lag] * x[i - lag];
		}
		best = std::max(best, cross / std::sqrt(a * b));
	}
	return best;
}

int distance(uint16_t a, uint16_t b) {
	return int16_t(uint16_t(a - b));
}

}

void Resampler::set_rate(int value) {
	value = std::clamp(value, 8000, 192000);
	if (value == rate)
		return;
	rate = value;
	step = double(rate) / VOICE_RATE;
	const double cutoff = std::min(1.0, 1.0 / step) * 0.94;
	const int half = int(std::ceil(16 / std::min(1.0, 1.0 / step)));
	taps = half * 2;
	table.assign(size_t(PHASES + 1) * taps, 0.0f);
	for (int p = 0; p <= PHASES; ++p) {
		double sum = 0;
		float *row = &table[size_t(p) * taps];
		for (int t = 0; t < taps; ++t) {
			const double x = t - (half - 1) - double(p) / PHASES;
			const double w = std::abs(x) >= half ? 0 : 0.42 + 0.5 * std::cos(PI * x / half) + 0.08 * std::cos(2 * PI * x / half);
			const double s = std::abs(x) < 1e-9 ? cutoff : std::sin(PI * cutoff * x) / (PI * x);
			row[t] = float(s * w);
			sum += s * w;
		}
		for (int t = 0; t < taps; ++t)
			row[t] = float(row[t] / sum);
	}
	reset();
}

void Resampler::reset() {
	line.assign(size_t(taps), 0.0f);
	at = 0;
}

void Resampler::run(const float *in, size_t count, std::vector<float> &out) {
	if (rate == VOICE_RATE) {
		out.insert(out.end(), in, in + count);
		return;
	}
	line.insert(line.end(), in, in + count);
	while (size_t(at) + taps <= line.size()) {
		const size_t base = size_t(at);
		const double phase = (at - double(base)) * PHASES;
		const int p = std::min(int(phase), PHASES - 1);
		const float mix = float(phase - p);
		const float *a = &table[size_t(p) * taps];
		const float *b = a + taps;
		float sum = 0;
		for (int t = 0; t < taps; ++t)
			sum += line[base + t] * (a[t] + (b[t] - a[t]) * mix);
		out.push_back(sum);
		at += step;
	}
	const size_t used = std::min(size_t(at), line.size());
	line.erase(line.begin(), line.begin() + long(used));
	at -= double(used);
}

void EchoGuard::reset() {
	far_past.fill(0);
	mic_past.fill(0);
	next = 0;
	ratio = 1;
}

float EchoGuard::likeness() const {
	const size_t size = far_past.size(), span = size - LAGS;
	std::array<float, 96> far, mic;
	for (size_t i = 0; i < size; ++i) {
		far[i] = std::log(far_past[(next + i) % size] + 0.001f);
		mic[i] = std::log(mic_past[(next + i) % size] + 0.001f);
	}
	float best = 0;
	for (size_t lag = 0; lag <= LAGS; ++lag) {
		float a = 0, b = 0, aa = 0, bb = 0, ab = 0;
		for (size_t i = LAGS; i < size; ++i) {
			const float x = far[i - lag], y = mic[i];
			a += x;
			b += y;
			aa += x * x;
			bb += y * y;
			ab += x * y;
		}
		const float n = float(span), spread = (aa - a * a / n) * (bb - b * b / n);
		if (spread > 1)
			best = std::max(best, (ab - a * b / n) / std::sqrt(spread));
	}
	return best;
}

bool EchoGuard::hears_speaker(float mic, float far) {
	far_past[next] = far;
	mic_past[next] = mic;
	next = (next + 1) % far_past.size();
	float loudest = 0;
	for (size_t i = 1; i <= LAGS; ++i)
		loudest = std::max(loudest, far_past[(next + far_past.size() - i) % far_past.size()]);
	if (loudest < 0.002f)
		return false;
	const float seen = mic / loudest;
	const bool alike = likeness() > 0.7f;
	const bool echo = alike || seen < ratio * 2;
	if (seen > ratio)
		ratio *= alike ? 1.12f : 1.002f;
	else
		ratio *= alike ? 0.98f : 0.99f;
	ratio = std::clamp(ratio, 0.03f, 4.0f);
	return echo;
}

void NoiseFloor::reset() {
	bucket = 0;
	filled = 0;
	count = 0;
	low = 1;
}

float NoiseFloor::track(float level) {
	low = std::min(low, level);
	if (++count == 20) {
		lows[bucket] = low;
		bucket = (bucket + 1) % lows.size();
		filled = std::min(filled + 1, int(lows.size()));
		count = 0;
		low = 1;
	}
	float floor = count ? low : lows[(bucket + lows.size() - 1) % lows.size()];
	for (int i = 0; i < filled; ++i)
		floor = std::min(floor, lows[size_t(i)]);
	return floor * 1.3f;
}

VoiceSender::VoiceSender() {
	std::random_device seed;
	sequence = uint16_t(seed());
	int error = 0;
	encoder = opus_encoder_create(VOICE_RATE, 1, OPUS_APPLICATION_VOIP, &error);
	if (error != OPUS_OK) {
		encoder = nullptr;
		return;
	}
	opus_encoder_ctl(encoder, OPUS_SET_BITRATE(BITRATE));
	opus_encoder_ctl(encoder, OPUS_SET_VBR(1));
	opus_encoder_ctl(encoder, OPUS_SET_VBR_CONSTRAINT(1));
	opus_encoder_ctl(encoder, OPUS_SET_INBAND_FEC(1));
	opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(EXPECTED_LOSS));
	opus_encoder_ctl(encoder, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
	opus_encoder_ctl(encoder, OPUS_SET_COMPLEXITY(5));
	set_rate(VOICE_RATE);
}

VoiceSender::~VoiceSender() {
	if (encoder)
		opus_encoder_destroy(encoder);
}

void VoiceSender::set_rate(int rate) {
	mic_rate.set_rate(rate);
	far_rate.set_rate(rate);
}

void VoiceSender::reset() {
	if (encoder)
		opus_encoder_ctl(encoder, OPUS_RESET_STATE);
	mic_rate.reset();
	far_rate.reset();
	mic_line.clear();
	far_line.clear();
	noise.reset();
	guard.reset();
	lead_count = 0;
	x1 = x2 = y1 = y2 = 0;
	loudness = 0;
	gate = 1;
	onset = 0;
	hold = 0;
	voiced = 0;
	unvoiced = 0;
	open = false;
	first = false;
	bundle.clear();
	sent.clear();
}

std::vector<VoicePacket> VoiceSender::take() {
	std::vector<VoicePacket> out;
	out.swap(sent);
	return out;
}

void VoiceSender::feed(const float *mic, const float *far, size_t count) {
	if (!encoder || !count)
		return;
	std::vector<float> a(count), b(count, 0.0f);
	for (size_t i = 0; i < count; ++i)
		a[i] = clean(mic[i]);
	if (far)
		for (size_t i = 0; i < count; ++i)
			b[i] = clean(far[i]);
	mic_rate.run(a.data(), count, mic_line);
	far_rate.run(b.data(), count, far_line);
	size_t used = 0;
	while (mic_line.size() - used >= VOICE_FRAME) {
		frame(&mic_line[used], &far_line[used]);
		used += VOICE_FRAME;
	}
	mic_line.erase(mic_line.begin(), mic_line.begin() + long(used));
	far_line.erase(far_line.begin(), far_line.begin() + long(used));
}

void VoiceSender::finish() {
	if (open)
		close();
	lead_count = 0;
	onset = 0;
}

void VoiceSender::close() {
	flush(true);
	open = false;
	hold = 0;
	gate = 1;
}

void VoiceSender::frame(const float *mic, const float *far) {
	constexpr double w = 2 * PI * 90 / VOICE_RATE;
	static const double c = std::cos(w), alpha = std::sin(w) / 1.41421356, a0 = 1 + alpha;
	static const float b0 = float((1 + c) / 2 / a0), a1 = float(-2 * c / a0), a2 = float((1 - alpha) / a0);
	VoiceFrame sound;
	for (int i = 0; i < VOICE_FRAME; ++i) {
		const float x = mic[i];
		const float y = b0 * (x - 2 * x1 + x2) - a1 * y1 - a2 * y2;
		x2 = x1;
		x1 = x;
		y2 = y1;
		y1 = std::abs(y) < 1e-12f ? 0.0f : y;
		sound[size_t(i)] = y;
	}
	loudness = rms(sound.data(), VOICE_FRAME);
	const float floor = std::max(noise.track(loudness), QUIETEST / OPEN_RATIO);
	const bool echo = guard.hears_speaker(loudness, rms(far, VOICE_FRAME));
	bool loud = !echo && loudness > floor * (open ? STAY_RATIO : OPEN_RATIO);
	voiced = loud && voicing(sound.data()) >= (wary ? WARY_VOICING : VOICING) ? voiced + 1 : 0;
	const bool spoken = voiced >= (wary ? WARY_RUN : 1);
	unvoiced = spoken ? 0 : unvoiced + 1;
	if (open && wary && unvoiced > WARY_REST)
		loud = false;

	if (loud) {
		const float wanted = std::clamp(SPEECH_TARGET / loudness, 0.5f, 12.0f);
		gain *= wanted < gain ? std::max(wanted / gain, 0.9f) : std::min(wanted / gain, 1.02f);
	}
	if (!open) {
		onset = loud ? onset + 1 : 0;
		std::move_backward(lead.begin(), lead.end() - 1, lead.end());
		lead[0] = sound;
		lead_count = std::min(lead_count + 1, lead.size());
		if (onset < 2 || !spoken)
			return;
		open = true;
		first = true;
		hold = HANGOVER;
		gate = 1;
		applied = 0;
		for (size_t i = wary ? lead_count : std::min(lead_count, LEAD); i-- > 0;) {
			encode(lead[i]);
			if (bundle.size() == VOICE_BUNDLE)
				flush(false);
		}
		lead_count = 0;
		return;
	}
	hold = loud ? HANGOVER : hold - 1;
	gate = loud ? 1.0f : echo ? 0.05f : std::max(gate * 0.8f, 0.2f);
	encode(sound);
	if (hold <= 0)
		close();
	else if (bundle.size() == VOICE_BUNDLE)
		flush(false);
}

void VoiceSender::encode(VoiceFrame sound) {
	float peak = 1e-6f;
	for (float v : sound)
		peak = std::max(peak, std::abs(v));
	const float to = std::min(gain * gate, PEAK / peak);
	const float from = std::min(applied, PEAK / peak);
	for (int i = 0; i < VOICE_FRAME; ++i)
		sound[size_t(i)] *= from + (to - from) * float(i + 1) / VOICE_FRAME;
	applied = to;
	VoicePacket packet(VOICE_FRAME_BYTES);
	const int size = opus_encode_float(encoder, sound.data(), VOICE_FRAME, packet.data(), int(packet.size()));
	if (size <= 0)
		return;
	packet.resize(size_t(size));
	bundle.push_back(std::move(packet));
}

void VoiceSender::flush(bool last) {
	if (bundle.empty() && !last)
		return;
	VoicePacket packet{ uint8_t(VERSION | (first ? FIRST : 0) | (last ? LAST : 0)), uint8_t(sequence), uint8_t(sequence >> 8) };
	for (const VoicePacket &f : bundle) {
		packet.push_back(uint8_t(f.size()));
		packet.insert(packet.end(), f.begin(), f.end());
	}
	++sequence;
	first = false;
	bundle.clear();
	sent.push_back(std::move(packet));
}

VoiceReceiver::VoiceReceiver() {
	int error = 0;
	decoder = opus_decoder_create(VOICE_RATE, 1, &error);
	if (error != OPUS_OK)
		decoder = nullptr;
}

VoiceReceiver::~VoiceReceiver() {
	if (decoder)
		opus_decoder_destroy(decoder);
}

VoiceReceiver::Bundle *VoiceReceiver::find(uint16_t sequence) {
	Bundle &b = slots[sequence % slots.size()];
	return b.full && b.sequence == sequence ? &b : nullptr;
}

int VoiceReceiver::depth() const {
	int newest = -1;
	for (const Bundle &b : slots)
		if (b.full)
			newest = std::max(newest, distance(b.sequence, next));
	return newest + 1;
}

bool VoiceReceiver::earliest(uint16_t &sequence) const {
	int best = int(slots.size());
	for (const Bundle &b : slots)
		if (b.full && distance(b.sequence, next) >= 0)
			best = std::min(best, distance(b.sequence, next));
	if (best == int(slots.size()))
		return false;
	sequence = uint16_t(next + best);
	return true;
}

void VoiceReceiver::clear() {
	for (Bundle &b : slots)
		b.full = false;
}

void VoiceReceiver::advance() {
	if (Bundle *b = find(next))
		b->full = false;
	++next;
	part = 0;
	gap = 0;
}

void VoiceReceiver::rest() {
	stage = Stage::idle;
	part = 0;
	gap = 0;
	idle = 0;
	clear();
}

bool VoiceReceiver::push(const uint8_t *data, size_t size) {
	if (!decoder || !data || size < 3 || size > VOICE_PACKET_BYTES)
		return false;
	if ((data[0] & VERSION_MASK) != VERSION || (data[0] & ~(VERSION_MASK | FLAGS)))
		return false;
	const bool last = data[0] & LAST;
	const uint16_t sequence = uint16_t(data[1] | data[2] << 8);
	std::vector<VoicePacket> frames;
	size_t at = 3;
	while (at < size) {
		const size_t length = data[at++];
		if (!length || length > size - at || frames.size() == VOICE_BUNDLE)
			return false;
		if (opus_packet_get_nb_samples(data + at, opus_int32(length), VOICE_RATE) != VOICE_FRAME)
			return false;
		frames.emplace_back(data + at, data + at + length);
		at += length;
	}
	if (frames.size() != VOICE_BUNDLE && !last)
		return false;

	const int size_of = int(slots.size());
	const int ahead = distance(sequence, next);
	if (stage == Stage::idle) {
		if (known && ahead < 0 && ahead > -size_of)
			return false;
		if (frames.empty())
			return false;
		if (known && !(data[0] & FIRST))
			target = std::min(target + 2, LONGEST);
		stage = Stage::waiting;
		waited = 0;
		late = false;
		next = sequence;
	} else if (ahead >= size_of || ahead <= -size_of * 2) {
		clear();
		stage = Stage::waiting;
		waited = 0;
		part = 0;
		gap = 0;
		next = sequence;
	} else if (ahead < 0) {
		if (stage != Stage::waiting)
			return false;
		next = sequence;
	}
	known = true;
	if (find(sequence))
		return false;
	Bundle &b = slots[sequence % slots.size()];
	b.full = true;
	b.last = last;
	b.sequence = sequence;
	b.frames = std::move(frames);
	return true;
}

void VoiceReceiver::decode(const VoicePacket *packet, bool recover, VoiceFrame &out) {
	int got = -1;
	if (packet)
		got = opus_decode_float(decoder, packet->data(), opus_int32(packet->size()), out.data(), VOICE_FRAME, recover);
	if (got != VOICE_FRAME)
		got = opus_decode_float(decoder, nullptr, 0, out.data(), VOICE_FRAME, 0);
	if (got != VOICE_FRAME)
		out.fill(0);
	const float to = 1 - float(std::min(gap, PATIENCE)) / PATIENCE;
	for (int i = 0; i < VOICE_FRAME; ++i)
		out[size_t(i)] = clean(out[size_t(i)]) * (fade + (to - fade) * float(i + 1) / VOICE_FRAME);
	fade = to;
}

bool VoiceReceiver::pull(VoiceFrame &out) {
	out.fill(0);
	if (stage == Stage::idle) {
		if (known && ++idle > STALE)
			known = false;
		return false;
	}
	if (stage == Stage::waiting) {
		if (++waited <= target)
			return true;
		if (!earliest(next)) {
			rest();
			return false;
		}
		stage = Stage::playing;
		part = 0;
		gap = 0;
		fade = 0;
	}
	if (depth() > DEEPEST) {
		const uint16_t resume = uint16_t(next + depth() - 2);
		while (next != resume)
			advance();
	}
	if (Bundle *b = find(next)) {
		if (gap) {
			late = true;
			target = std::min(target + 1, LONGEST);
			gap = 0;
		}
		if (part < int(b->frames.size()))
			decode(&b->frames[size_t(part++)], false, out);
		if (part < int(b->frames.size()))
			return true;
		const bool last = b->last;
		advance();
		if (last) {
			if (!late)
				target = std::max(target - 1, SHORTEST);
			if (earliest(next)) {
				stage = Stage::waiting;
				waited = 0;
				late = false;
			} else {
				rest();
			}
		}
		return true;
	}
	++concealed;
	uint16_t later;
	if (earliest(later)) {
		part = std::max(part, std::min(gap, VOICE_BUNDLE - 1));
		gap = 0;
		Bundle *after = part == VOICE_BUNDLE - 1 ? find(uint16_t(next + 1)) : nullptr;
		decode(after && !after->frames.empty() ? &after->frames[0] : nullptr, true, out);
		if (++part == VOICE_BUNDLE)
			advance();
		return true;
	}
	++gap;
	decode(nullptr, false, out);
	if (gap >= PATIENCE)
		rest();
	return true;
}

}
