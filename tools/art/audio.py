import wave

import numpy as np

RATE = 48000


def biquad(hz, b, a):
    z = np.exp(-2j * np.pi * hz / RATE)
    return (b[0] + b[1] * z + b[2] * z * z) / (a[0] + a[1] * z + a[2] * z * z)


def weighting(hz):
    shelf = biquad(hz, [1.53512485958697, -2.69169618940638, 1.19839281085285], [1, -1.69065929318241, 0.73248077421585])
    return shelf * biquad(hz, [1, -2, 1], [1, -1.99004745483398, 0.99007225036621])


def weighted(x):
    size = len(x) + RATE // 4
    return np.fft.irfft(np.fft.rfft(x, size, axis=0) * weighting(np.fft.rfftfreq(size, 1 / RATE))[:, None], size, axis=0)[: len(x)]


def stereo(x):
    return np.repeat(x[:, None], 2, axis=1) if x.ndim == 1 else x


def blocks(x, seconds=0.4, step=0.1):
    size = int(RATE * seconds)
    x = weighted(stereo(x))
    if len(x) < size:
        x = np.vstack([x, np.zeros((size - len(x), 2))])
    total = np.vstack([np.zeros((1, 2)), np.cumsum(x * x, axis=0)])
    at = np.arange(0, len(x) - size + 1, int(RATE * step))
    return ((total[at + size] - total[at]) / size).sum(axis=1)


def loudness(power):
    return -0.691 + 10 * np.log10(np.maximum(power, 1e-12))


def momentary(x):
    return float(loudness(blocks(x).max()))


def integrated(x):
    power = blocks(x)
    power = power[loudness(power) > -70]
    if len(power) == 0:
        return -120.0
    return float(loudness(power[loudness(power) > loudness(power.mean()) - 10].mean()))


def centroid(x):
    x = stereo(x).mean(axis=1)
    power = np.abs(np.fft.rfft(x, max(len(x), 4096))) ** 2
    hz = np.fft.rfftfreq(max(len(x), 4096), 1 / RATE)
    return float((power * hz).sum() / power.sum())


def decay(x, drop=20):
    x = stereo(x).mean(axis=1)
    tail = np.cumsum((x * x)[::-1])[::-1]
    peak = int(np.argmax(np.abs(x)))
    below = np.nonzero(tail[peak:] < tail[peak] * 10 ** (-drop / 10))[0]
    return float(below[0] / RATE) if len(below) else float((len(x) - peak) / RATE)


def crest(x):
    return float(20 * np.log10(np.max(np.abs(x)) / np.sqrt(np.mean(x * x))))


def peak(x):
    return float(20 * np.log10(np.max(np.abs(x))))


def read(path):
    with wave.open(str(path)) as w:
        x = np.frombuffer(w.readframes(w.getnframes()), "<i2").astype(float) / 32768
        return x.reshape(-1, 2) if w.getnchannels() == 2 else x


def write(path, x):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1 if x.ndim == 1 else 2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(np.round(x * 32767).astype("<i2").tobytes())
