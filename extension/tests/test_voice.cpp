#include "../voice_engine.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>
#include <tuple>

using namespace nf;
using Sound = std::vector<float>;

static int failures = 0;

static void expect(bool ok, const char *what) {
	if (!ok) {
		++failures;
		std::printf("FAILED %s\n", what);
	}
}

static const double TAU = 6.283185307179586;

static Sound hiss(double seconds, int rate, float level, uint32_t seed) {
	std::mt19937 rng(seed);
	std::normal_distribution<float> n(0, level);
	Sound out(size_t(seconds * rate));
	for (float &v : out)
		v = n(rng);
	return out;
}

static Sound speech(double seconds, int rate, float level, uint32_t seed, double pitch) {
	static const double vowels[5][3] = { { 730, 1090, 2440 }, { 270, 2290, 3010 }, { 300, 870, 2240 }, { 530, 1840, 2480 }, { 570, 840, 2410 } };
	std::mt19937 rng(seed);
	std::normal_distribution<double> noise(0, 1);
	Sound out(size_t(seconds * rate), 0.0f);
	size_t at = 0;
	double phase = 0;
	while (at < out.size()) {
		const double *formant = vowels[rng() % 5];
		const size_t length = size_t(rate * (0.14 + (rng() % 100) * 0.0012));
		const bool fricative = rng() % 4 == 0;
		const double start = pitch * (0.9 + (rng() % 40) * 0.006);
		double z[3][2] = {};
		for (size_t i = 0; i < length && at + i < out.size(); ++i) {
			const double t = double(i) / length;
			phase += start * (1 - 0.15 * t) / rate;
			double pulse = 0;
			if (phase >= 1) {
				phase -= 1;
				pulse = 1;
			}
			const double source = fricative && t < 0.3 ? noise(rng) * 0.12 : pulse;
			double v = 0;
			for (int f = 0; f < 3; ++f) {
				const double r = std::exp(-3.14159 * (80 + 40 * f) / rate);
				const double y = source + 2 * r * std::cos(TAU * formant[f] / rate) * z[f][0] - r * r * z[f][1];
				z[f][1] = z[f][0];
				z[f][0] = y;
				v += y * (1.0 / (1 + f));
			}
			out[at + i] = float(v * std::sin(3.14159 * std::min(1.0, t * 1.02)));
		}
		at += length + size_t(rate * (rng() % 5 == 0 ? 0.12 : 0.02));
	}
	double sum = 0;
	for (float v : out)
		sum += double(v) * v;
	const float k = level / float(std::sqrt(sum / double(out.size())));
	for (float &v : out)
		v = std::clamp(v * k, -1.0f, 1.0f);
	return out;
}

static Sound add(Sound a, const Sound &b, float k = 1, size_t late = 0) {
	for (size_t i = late; i < a.size() && i - late < b.size(); ++i)
		a[i] += b[i - late] * k;
	return a;
}

static Sound join(const Sound &a, const Sound &b) {
	Sound out = a;
	out.insert(out.end(), b.begin(), b.end());
	return out;
}

struct Timed {
	double at;
	VoicePacket packet;
};

static std::vector<Timed> send(VoiceSender &s, const Sound &mic, const Sound *far, int rate) {
	std::vector<Timed> out;
	const size_t step = size_t(rate / 60);
	for (size_t i = 0; i < mic.size(); i += step) {
		const size_t n = std::min(step, mic.size() - i);
		s.feed(&mic[i], far ? &(*far)[i] : nullptr, n);
		for (VoicePacket &p : s.take())
			out.push_back({ double(i + n) / rate, std::move(p) });
	}
	return out;
}

static Sound receive(VoiceReceiver &r, const std::vector<Timed> &packets, double seconds) {
	Sound out;
	size_t next = 0;
	VoiceFrame f;
	for (double t = 0; t < seconds; t += 0.02) {
		while (next < packets.size() && packets[next].at <= t) {
			r.push(packets[next].packet.data(), packets[next].packet.size());
			++next;
		}
		r.pull(f);
		out.insert(out.end(), f.begin(), f.end());
	}
	return out;
}

static std::vector<std::vector<float>> bands(const Sound &s) {
	constexpr int size = 1024, count = 18;
	std::vector<std::vector<float>> out;
	for (size_t at = 0; at + size <= s.size(); at += 960) {
		std::vector<float> row(count);
		for (int b = 0; b < count; ++b) {
			const double low = 150 * std::pow(40.0, double(b) / count), high = 150 * std::pow(40.0, double(b + 1) / count);
			double sum = 1e-7;
			for (int k = 0; k < 3; ++k) {
				const double w = TAU * (low + (high - low) * (k + 0.5) / 3) / VOICE_RATE;
				double re = 0, im = 0;
				for (int i = 0; i < size; i += 2) {
					const double h = 0.5 - 0.5 * std::cos(TAU * i / size);
					re += s[at + size_t(i)] * h * std::cos(w * i);
					im += s[at + size_t(i)] * h * std::sin(w * i);
				}
				sum += (re * re + im * im) / (size * size);
			}
			row[size_t(b)] = float(10 * std::log10(sum));
		}
		out.push_back(row);
	}
	return out;
}

static double correlation(const std::vector<std::vector<float>> &a, const std::vector<std::vector<float>> &b, int shift) {
	double sx = 0, sy = 0, sxx = 0, syy = 0, sxy = 0;
	long n = 0;
	for (size_t i = 0; i < a.size(); ++i) {
		const size_t j = i + size_t(shift);
		if (j >= b.size())
			break;
		for (size_t k = 0; k < a[i].size(); ++k) {
			const double x = std::max(a[i][k], -65.0f), y = std::max(b[j][k], -65.0f);
			sx += x;
			sy += y;
			sxx += x * x;
			syy += y * y;
			sxy += x * y;
			++n;
		}
	}
	const double d = std::sqrt((sxx - sx * sx / n) * (syy - sy * sy / n));
	return d > 0 ? (sxy - sx * sy / n) / d : 0;
}

struct Quality {
	double match = 0;
	int delay = 0;
};

static Quality compare(const Sound &in, const Sound &out) {
	const auto a = bands(in);
	Quality best;
	for (int offset = 0; offset < 960; offset += 240) {
		const auto b = bands(Sound(out.begin() + offset, out.end()));
		for (int shift = 3; shift < 40; ++shift) {
			const double c = correlation(a, b, shift);
			if (c > best.match)
				best = { c, shift * 20 + offset / 48 };
		}
	}
	return best;
}

static double level(const Sound &s) {
	double sum = 0;
	for (float v : s)
		sum += double(v) * v;
	return std::sqrt(sum / double(std::max<size_t>(1, s.size())));
}

static size_t bytes(const std::vector<Timed> &p) {
	size_t sum = 0;
	for (const Timed &t : p)
		sum += t.packet.size();
	return sum;
}

static void resampling() {
	for (int rate : { 8000, 16000, 22050, 44100, 48000, 96000, 192000 }) {
		Resampler r;
		r.set_rate(rate);
		Sound in(static_cast<size_t>(rate)), out;
		for (size_t i = 0; i < in.size(); ++i)
			in[i] = float(0.5 * std::sin(TAU * 1000 * double(i) / rate));
		for (size_t i = 0; i < in.size(); i += 333)
			r.run(&in[i], std::min<size_t>(333, in.size() - i), out);
		double re = 0, im = 0, total = 0;
		const size_t from = 4800, count = 38400;
		for (size_t i = 0; i < count; ++i) {
			const double v = out[from + i];
			re += v * std::cos(TAU * 1000 * double(i) / VOICE_RATE);
			im += v * std::sin(TAU * 1000 * double(i) / VOICE_RATE);
			total += v * v;
		}
		const double tone = 2 * (re * re + im * im) / count;
		const double snr = 10 * std::log10(tone / std::max(1e-12, total - tone));
		std::printf("resample %6d Hz: %5zu samples per second out, 1 kHz tone %.0f dB above error\n", rate, out.size(), snr);
		expect(std::abs(int(out.size()) - VOICE_RATE) < 200, "resampled length");
		expect(snr > 60, "resampler accuracy");
	}
}

static void silence() {
	VoiceSender quiet;
	quiet.set_rate(44100);
	expect(send(quiet, Sound(44100 * 30, 0.0f), nullptr, 44100).empty(), "digital silence sends nothing");
	VoiceSender room;
	room.set_rate(44100);
	const size_t still = send(room, hiss(30, 44100, 0.004f, 5), nullptr, 44100).size();
	VoiceSender loud;
	loud.set_rate(44100);
	const size_t fan = send(loud, join(hiss(5, 44100, 0.002f, 6), hiss(25, 44100, 0.03f, 7)), nullptr, 44100).size();
	Sound clicks = hiss(30, 44100, 0.001f, 8);
	for (size_t i = 44100; i + 400 < clicks.size(); i += 44100)
		for (size_t j = 0; j < 400; ++j)
			clicks[i + j] += float(0.5 * std::exp(-double(j) / 60) * std::sin(double(j) * 0.4));
	VoiceSender taps;
	taps.set_rate(44100);
	const size_t tapped = send(taps, clicks, nullptr, 44100).size();
	std::printf("packets in 30 s: room noise %zu, fan switched on %zu, table taps %zu\n", still, fan, tapped);
	expect(still == 0 && fan == 0 && tapped == 0, "noise sends nothing");
}

static void quality() {
	for (int rate : { 16000, 44100, 48000 }) {
		for (float loudness : { 0.02f, 0.1f }) {
			const Sound voice = speech(20, rate, loudness, 11, 130);
			const Sound mic = add(join(join(hiss(2, rate, 0.0f, 1), voice), Sound(size_t(rate) * 3, 0.0f)), hiss(25, rate, 0.001f, 3));
			VoiceSender s;
			s.set_rate(rate);
			const auto packets = send(s, mic, nullptr, rate);
			VoiceReceiver r;
			const Sound out = receive(r, packets, 26);
			Resampler up;
			up.set_rate(rate);
			Sound reference;
			up.run(mic.data(), mic.size(), reference);
			const Quality q = compare(reference, out);
			const double talk = packets.empty() ? 1 : packets.back().at - packets.front().at;
			double burst = 0;
			for (size_t i = 0; i < packets.size(); ++i) {
				size_t n = 0;
				while (i + n < packets.size() && packets[i + n].at < packets[i].at + 1)
					++n;
				burst = std::max(burst, double(n));
			}
			size_t largest = 0;
			for (const Timed &p : packets)
				largest = std::max(largest, p.packet.size());
			std::printf("speech %5d Hz in at %.2f: %.1f packets/s (most in one second %.0f), %.0f bytes mean, %zu largest, %.1f kbps, match %.3f, delay %d ms, level %.3f\n", rate, double(loudness), double(packets.size()) / talk, burst, double(bytes(packets)) / double(packets.size()), largest, double(bytes(packets)) * 8 / talk / 1000, q.match, q.delay, level(Sound(out.begin() + 48000 * 4, out.begin() + 48000 * 20)));
			expect(burst <= 18, "under 20 packets a second");
			expect(largest <= 600, "packet size");
			expect(q.match > 0.8, "clean quality");
			expect(packets.back().at < 23.2, "stops after speech");
			expect(r.lost() == 0, "nothing lost on a clean link");
		}
	}
}

static void network() {
	const int rate = 44100;
	const Sound mic = add(join(join(Sound(rate, 0.0f), speech(40, rate, 0.08f, 21, 190)), Sound(rate * 2, 0.0f)), hiss(43, rate, 0.001f, 4));
	VoiceSender s;
	s.set_rate(rate);
	const auto packets = send(s, mic, nullptr, rate);
	Resampler up;
	up.set_rate(rate);
	Sound reference;
	up.run(mic.data(), mic.size(), reference);
	const double unrelated = compare(join(join(Sound(VOICE_RATE, 0.0f), speech(40, VOICE_RATE, 0.08f, 22, 120)), Sound(VOICE_RATE * 2, 0.0f)), reference).match;
	std::printf("match between two unrelated voices %.3f\n", unrelated);
	expect(unrelated < 0.6, "the measure tells voices apart");
	struct Link {
		const char *name;
		double loss, jitter, twice, broken, least;
	};
	for (const Link &l : { Link{ "clean", 0, 0, 0, 0, 0.8 }, Link{ "5% loss", 0.05, 0, 0, 0, 0.76 }, Link{ "10% loss", 0.1, 0, 0, 0, 0.72 }, Link{ "20% loss", 0.2, 0, 0, 0, 0.62 }, Link{ "90 ms jitter, reordered, 10% twice", 0, 0.09, 0.1, 0, 0.7 }, Link{ "5% corrupt", 0, 0, 0, 0.05, 0.7 }, Link{ "all of it", 0.05, 0.06, 0.1, 0.05, 0.6 } }) {
		std::mt19937 rng(99);
		auto chance = [&](double p) { return double(rng() % 100000) < p * 100000; };
		std::vector<Timed> wire;
		for (const Timed &p : packets) {
			if (chance(l.loss))
				continue;
			Timed t = p;
			t.at += l.jitter * double(rng() % 1000) / 1000;
			if (chance(l.broken))
				for (int i = 0; i < 6; ++i)
					t.packet[rng() % t.packet.size()] = uint8_t(rng());
			wire.push_back(t);
			if (chance(l.twice)) {
				t.at += 0.05;
				wire.push_back(t);
			}
		}
		std::stable_sort(wire.begin(), wire.end(), [](const Timed &a, const Timed &b) { return a.at < b.at; });
		VoiceReceiver r;
		const Sound out = receive(r, wire, 44);
		const Quality q = compare(reference, out);
		std::printf("network %-36s match %.3f, delay %d ms, %ld frames concealed\n", l.name, q.match, q.delay, r.lost());
		expect(q.match > l.least, l.name);
		expect(!r.active(), "receiver rests after speech");
	}
}

static void echo() {
	const int rate = 44100;
	const Sound far = join(join(Sound(rate, 0.0f), speech(20, rate, 0.1f, 31, 110)), Sound(rate * 2, 0.0f));
	const Sound room = hiss(23, rate, 0.001f, 9);
	for (float strength : { 0.05f, 0.3f, 1.0f }) {
		Sound mic = add(add(room, far, strength, size_t(rate * 0.18)), far, strength * 0.4f, size_t(rate * 0.23));
		VoiceSender guarded, open;
		guarded.set_rate(rate);
		open.set_rate(rate);
		const size_t with = send(guarded, mic, &far, rate).size();
		const size_t without = send(open, mic, nullptr, rate).size();
		std::printf("echo at %.2f of the speaker: %zu packets with the guard, %zu without\n", double(strength), with, without);
		expect(with * 20 <= without, "echo is held back");
	}
	const Sound turned = join(add(room, far, 0.05f, size_t(rate * 0.18)), add(room, far, 0.5f, size_t(rate * 0.18)));
	VoiceSender s;
	s.set_rate(rate);
	const Sound twice = join(far, far);
	const size_t leaked = send(s, turned, &twice, rate).size();
	std::printf("speaker turned up tenfold: %zu packets of echo before the guard adapts\n", leaked);
	expect(leaked < 100, "guard adapts to volume");
	const Sound near = join(join(Sound(size_t(rate) * 10, 0.0f), speech(6, rate, 0.12f, 41, 210)), Sound(size_t(rate) * 7, 0.0f));
	for (float strength : { 0.0f, 0.2f }) {
		VoiceSender s;
		s.set_rate(rate);
		const auto packets = send(s, add(add(room, far, strength, size_t(rate * 0.18)), near), &far, rate);
		size_t during = 0;
		for (const Timed &p : packets)
			during += p.at > 10 && p.at < 16.5;
		std::printf("talking over others with echo at %.2f: %zu of about 100 packets sent\n", double(strength), during);
		expect(during > 60, "own voice gets through");
	}
}

static Sound thuds(double seconds, int rate, double gap, double tone, float level) {
	Sound out(size_t(seconds * rate), 0.0f);
	std::mt19937 rng(5);
	std::normal_distribution<double> noise(0, 1);
	for (double at = 0.5; at < seconds; at += gap * (0.9 + (rng() % 20) * 0.01)) {
		const double f = 110 + rng() % 240;
		for (size_t i = 0; i < size_t(rate * 0.12); ++i) {
			const size_t to = size_t(at * rate) + i;
			const double t = double(i) / rate;
			if (to < out.size())
				out[to] += float(level * (tone * std::sin(TAU * f * t) * std::exp(-t / 0.018) + 0.5 * noise(rng) * std::exp(-t / 0.006)));
		}
	}
	return out;
}

static void table() {
	const int rate = 48000;
	const Sound room = hiss(20, rate, 0.0005f, 3);
	for (const auto &[what, gap, tone] : { std::tuple{ "cards", 0.06, 0.08 }, std::tuple{ "dice", 0.25, 1.0 } }) {
		const Sound taps = add(room, thuds(20, rate, gap, tone, 0.3f));
		VoiceSender wary, plain;
		wary.set_wary(true);
		const size_t with = send(wary, taps, nullptr, rate).size();
		const size_t without = send(plain, taps, nullptr, rate).size();
		std::printf("%s every %.0f ms: %zu packets when wary, %zu otherwise\n", what, gap * 1000, with, without);
		expect(with == 0, "table sounds do not open the microphone");
		for (float loudness : { 0.02f, 0.1f }) {
			const Sound voice = join(join(Sound(size_t(rate) * 3, 0.0f), speech(6, rate, loudness, 71, 120)), Sound(size_t(rate) * 11, 0.0f));
			VoiceSender s;
			s.set_wary(true);
			const auto packets = send(s, add(add(room, thuds(20, rate, gap, tone, 0.1f)), voice), nullptr, rate);
			size_t during = 0, after = 0;
			for (const Timed &p : packets) {
				during += p.at > 3 && p.at < 9.5;
				after += p.at > 10.5;
			}
			std::printf("talking at %.2f over them: %zu of about 100 packets sent, %zu afterwards\n", double(loudness), during, after);
			expect(during > 85 && after == 0, "own voice gets through and the microphone closes again");
		}
	}
}

static void hostile() {
	const Sound voice = speech(6, VOICE_RATE, 0.1f, 51, 150);
	VoiceSender s;
	const auto packets = send(s, voice, nullptr, VOICE_RATE);
	std::mt19937 rng(7);
	VoiceReceiver r;
	VoiceFrame f;
	long taken = 0, tried = 0;
	bool sane = true;
	auto feed = [&](const VoicePacket &p) {
		taken += r.push(p.data(), p.size());
		if (++tried % 2 == 0) {
			r.pull(f);
			for (float v : f)
				sane = sane && std::isfinite(v) && std::abs(v) <= 1;
		}
	};
	for (int i = 0; i < 60000; ++i) {
		VoicePacket p(rng() % 1300);
		for (uint8_t &b : p)
			b = uint8_t(rng());
		if (p.size() > 2 && i % 2)
			p[0] = uint8_t(0x50 | rng() % 4);
		feed(p);
	}
	for (int i = 0; i < 120000; ++i) {
		VoicePacket p = packets[rng() % packets.size()].packet;
		const uint16_t sequence = uint16_t(i / 2 + int(rng() % 9) - 4);
		p[1] = uint8_t(sequence);
		p[2] = uint8_t(sequence >> 8);
		switch (rng() % 4) {
			case 0:
				p.resize(rng() % p.size());
				break;
			case 1:
				p.push_back(uint8_t(rng()));
				break;
			case 2:
				for (int k = 0; k < 4; ++k)
					p[3 + rng() % (p.size() - 3)] = uint8_t(rng());
				break;
			default:
				for (size_t k = 5; k < p.size(); ++k)
					if (rng() % 3 == 0)
						p[k] = uint8_t(rng());
		}
		feed(p);
	}
	expect(!r.push(nullptr, 0), "empty packet");
	expect(sane, "output stays finite and in range");
	expect(taken > 1000, "some damaged packets reach the decoder");
	std::printf("hostile packets: %ld fed, %ld accepted, no crash\n", tried, taken);

	VoiceSender wild;
	wild.set_rate(-5);
	Sound bad(50000);
	for (float &v : bad) {
		const uint32_t x = rng();
		std::memcpy(&v, &x, 4);
	}
	for (int rate : { 0, 8000, 44100, 9999999 }) {
		wild.set_rate(rate);
		wild.feed(bad.data(), bad.data(), bad.size());
	}
	for (const VoicePacket &p : wild.take())
		expect(p.size() <= VOICE_PACKET_BYTES, "bounded packet");
	wild.finish();
	wild.reset();
}

static void restarts() {
	const Sound voice = speech(3, VOICE_RATE, 0.1f, 61, 150);
	VoiceReceiver r;
	size_t heard = 0;
	for (int i = 0; i < 20; ++i) {
		VoiceSender s;
		const auto packets = send(s, voice, nullptr, VOICE_RATE);
		s.finish();
		const auto rest = s.take();
		expect(rest.size() == 1 && (rest[0][0] & 2), "finish marks the end");
		auto all = packets;
		for (const VoicePacket &p : rest)
			all.push_back({ 3, p });
		heard += level(receive(r, all, 4)) > 0.02;
	}
	expect(heard == 20, "a speaker who starts again is heard");
	std::printf("restarts: heard %zu of 20\n", heard);
}

int main() {
	resampling();
	silence();
	quality();
	network();
	echo();
	table();
	hostile();
	restarts();
	std::printf(failures ? "%d FAILED\n" : "voice: all passed\n", failures);
	return failures != 0;
}
