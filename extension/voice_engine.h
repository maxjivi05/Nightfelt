#pragma once
#include <array>
#include <cstdint>
#include <memory>
#include <vector>

struct OpusDecoder;
struct OpusEncoder;

namespace nf {

constexpr int VOICE_RATE = 48000;
constexpr int VOICE_FRAME = 960;
constexpr int VOICE_BUNDLE = 3;
constexpr int VOICE_SEATS = 16;
constexpr size_t VOICE_FRAME_BYTES = 255;
constexpr size_t VOICE_PACKET_BYTES = 3 + VOICE_BUNDLE * (1 + VOICE_FRAME_BYTES);

using VoicePacket = std::vector<uint8_t>;
using VoiceFrame = std::array<float, VOICE_FRAME>;

class Resampler {
public:
	void set_rate(int rate);
	void reset();
	void run(const float *in, size_t count, std::vector<float> &out);

private:
	int rate = 0;
	int taps = 0;
	double step = 1;
	double at = 0;
	std::vector<float> table;
	std::vector<float> line;
};

class EchoGuard {
public:
	bool hears_speaker(float mic, float far);
	float coupling() const { return ratio; }
	void reset();

private:
	static constexpr size_t LAGS = 25;
	std::array<float, 96> far_past{};
	std::array<float, 96> mic_past{};
	size_t next = 0;
	float ratio = 1;

	float likeness() const;
};

class NoiseFloor {
public:
	float track(float level);
	void reset();

private:
	std::array<float, 8> lows{};
	size_t bucket = 0;
	int filled = 0;
	int count = 0;
	float low = 1;
};

class VoiceSender {
public:
	VoiceSender();
	~VoiceSender();
	bool ready() const { return encoder != nullptr; }
	void set_rate(int rate);
	void feed(const float *mic, const float *far, size_t count);
	void finish();
	void reset();
	void set_wary(bool value) { wary = value; }
	bool speaking() const { return open; }
	float level() const { return loudness; }
	float echo() const { return guard.coupling(); }
	std::vector<VoicePacket> take();

private:
	OpusEncoder *encoder = nullptr;
	Resampler mic_rate, far_rate;
	std::vector<float> mic_line, far_line;
	NoiseFloor noise;
	EchoGuard guard;
	std::array<VoiceFrame, 8> lead{};
	size_t lead_count = 0;
	float x1 = 0, x2 = 0, y1 = 0, y2 = 0;
	float loudness = 0;
	float gain = 4;
	float gate = 1;
	float applied = 1;
	int onset = 0;
	int hold = 0;
	int voiced = 0;
	int unvoiced = 0;
	bool wary = false;
	bool open = false;
	bool first = false;
	uint16_t sequence;
	std::vector<VoicePacket> bundle;
	std::vector<VoicePacket> sent;

	void frame(const float *mic, const float *far);
	void encode(VoiceFrame sound);
	void flush(bool last);
	void close();
};

class VoiceReceiver {
public:
	VoiceReceiver();
	~VoiceReceiver();
	bool push(const uint8_t *data, size_t size);
	bool pull(VoiceFrame &out);
	bool active() const { return stage != Stage::idle; }
	bool talking() const { return stage == Stage::playing; }
	int delay() const { return target; }
	long lost() const { return concealed; }

private:
	enum class Stage { idle, waiting, playing };
	struct Bundle {
		bool full = false;
		bool last = false;
		uint16_t sequence = 0;
		std::vector<VoicePacket> frames;
	};

	OpusDecoder *decoder = nullptr;
	std::array<Bundle, 16> slots;
	Stage stage = Stage::idle;
	uint16_t next = 0;
	bool known = false;
	int part = 0;
	int waited = 0;
	int target = 7;
	int gap = 0;
	int idle = 0;
	bool late = false;
	long concealed = 0;
	float fade = 0;

	Bundle *find(uint16_t sequence);
	int depth() const;
	bool earliest(uint16_t &sequence) const;
	void clear();
	void advance();
	void rest();
	void decode(const VoicePacket *packet, bool recover, VoiceFrame &out);
};

}
