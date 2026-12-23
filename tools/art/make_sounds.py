import wave
from pathlib import Path

import numpy as np

OUT = Path(__file__).resolve().parents[2] / "game" / "sounds"
OUT.mkdir(parents=True, exist_ok=True)
RATE = 44100
rng = np.random.default_rng(11)


def t(seconds):
    return np.arange(int(RATE * seconds)) / RATE


def band(noise, low, high):
    f = np.fft.rfft(noise)
    hz = np.fft.rfftfreq(len(noise), 1 / RATE)
    shape = 1 / (1 + (low / np.maximum(hz, 1)) ** 4) / (1 + (hz / high) ** 4)
    return np.fft.irfft(f * shape, len(noise))


def norm(x, peak):
    fade = min(200, len(x) // 4)
    x[-fade:] *= np.linspace(1, 0, fade)
    return x / np.max(np.abs(x)) * peak


def save(name, x, peak=0.7):
    x = norm(np.asarray(x, float), peak)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((x * 32767).astype("<i2").tobytes())


def noise(seconds):
    return rng.standard_normal(int(RATE * seconds))


for i in range(4):
    d = 0.16 + 0.02 * i
    x = t(d)
    slide = band(noise(d), 1400 + 200 * i, 7500) * np.sin(np.pi * np.clip(x / d, 0, 1)) ** 1.6
    slide += band(noise(d), 300, 1200) * 0.25 * np.exp(-((x - d * 0.75) / 0.02) ** 2)
    save(f"slide_{i}", slide, 0.35)
for i in range(4):
    x = t(0.14)
    tap = band(noise(0.14), 500 + 80 * i, 4200) * np.exp(-x * 70) + 0.6 * np.sin(2 * np.pi * (150 + 12 * i) * x) * np.exp(-x * 48)
    save(f"place_{i}", tap, 0.6)
x = t(0.62)
riffle = np.zeros_like(x)
for k in range(34):
    at = 0.02 + 0.5 * (k / 34) ** 0.9
    riffle += band(noise(0.62), 1500, 8000) * np.exp(-((x - at) / 0.0035) ** 2) * (0.6 + 0.4 * rng.random())
save("shuffle", riffle, 0.5)


def bell(freqs, seconds, decay, detune=1.003):
    x = t(seconds)
    y = np.zeros_like(x)
    for f, a, delay in freqs:
        u = np.clip(x - delay, 0, None)
        on = x >= delay
        for m, g, dk in ((1, 1, 1), (2.756, 0.32, 1.9), (5.404, 0.12, 3.2)):
            y += on * a * g * (np.sin(2 * np.pi * f * m * u) + 0.5 * np.sin(2 * np.pi * f * m * detune * u)) * np.exp(-u * decay * dk) * np.clip(u / 0.004, 0, 1)
    return y


save("trick", bell([(523.25, 0.7, 0), (783.99, 0.6, 0.07)], 0.9, 6), 0.32)
save("turn", bell([(659.25, 0.6, 0)], 0.6, 8), 0.24)
save("win", bell([(392, 0.7, 0), (523.25, 0.7, 0.13), (659.25, 0.7, 0.26), (783.99, 0.8, 0.39), (1046.5, 0.7, 0.55)], 2.4, 2.6), 0.42)
save("lose", bell([(392, 0.7, 0), (311.13, 0.7, 0.2), (261.63, 0.8, 0.42)], 1.9, 3), 0.34)
x = t(0.07)
save("click", band(noise(0.07), 900, 5200) * np.exp(-x * 160) + 0.35 * np.sin(2 * np.pi * 880 * x) * np.exp(-x * 90), 0.26)
for i in range(4):
    x = t(0.11)
    f = 1500 + 260 * i
    y = band(noise(0.11), 1100, 6200) * np.exp(-x * 120) + 0.55 * np.sin(2 * np.pi * f * x) * np.exp(-x * 75) + 0.4 * np.sin(2 * np.pi * 240 * x) * np.exp(-x * 60)
    save(f"dice_{i}", y, 0.55)
