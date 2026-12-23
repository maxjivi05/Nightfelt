import json
import subprocess
import tempfile
import zlib
from pathlib import Path

import numpy as np

from audio import RATE, biquad, integrated, momentary, write

GAME = Path(__file__).resolve().parents[2] / "game"
OUT = GAME / "sounds"
TAU = 2 * np.pi
CEILING = 0.63
FIRE_SECONDS = 72

F4, G4, A4, C5, D5, F5, G5, A5, C6 = 349.23, 392.0, 440.0, 523.25, 587.33, 698.46, 783.99, 880.0, 1046.5
F3, BB3, C4, D4 = 174.61, 233.08, 261.63, 293.66

rng = np.random.default_rng(0)


def span(seconds):
    return int(round(RATE * seconds))


def clock(seconds):
    return np.arange(span(seconds)) / RATE


def low(cut, q=0.707):
    w = TAU * cut / RATE
    a = np.sin(w) / (2 * q)
    c = np.cos(w)
    return lambda hz: biquad(hz, [(1 - c) / 2, 1 - c, (1 - c) / 2], [1 + a, -2 * c, 1 - a])


def high(cut, q=0.707):
    w = TAU * cut / RATE
    a = np.sin(w) / (2 * q)
    c = np.cos(w)
    return lambda hz: biquad(hz, [(1 + c) / 2, -1 - c, (1 + c) / 2], [1 + a, -2 * c, 1 - a])


def bell(cut, gain, q=1.0):
    w = TAU * cut / RATE
    a = np.sin(w) / (2 * q)
    g = 10 ** (gain / 40)
    c = np.cos(w)
    return lambda hz: biquad(hz, [1 + a * g, -2 * c, 1 - a * g], [1 + a / g, -2 * c, 1 - a / g])


def shape(x, *filters, ring=False):
    size = len(x) if ring else len(x) + 8192
    f = np.fft.rfft(x, size, axis=0)
    hz = np.fft.rfftfreq(size, 1 / RATE)
    for h in filters:
        f *= h(hz) if x.ndim == 1 else h(hz)[:, None]
    return np.fft.irfft(f, size, axis=0)[: len(x)]


def convolve(a, b):
    size = len(a) + len(b) - 1
    return np.fft.irfft(np.fft.rfft(a, size) * np.fft.rfft(b, size), size)


def add(to, x, at=0.0, gain=1.0):
    start = span(at)
    n = min(len(x), len(to) - start)
    if n > 0:
        to[start : start + n] += x[:n] * gain
    return to


def modes(seconds, table):
    x = clock(seconds)
    out = np.zeros(len(x))
    for f, tau, gain in table:
        if f < RATE * 0.45:
            out += gain * np.sin(TAU * f * x + rng.uniform(0, 0.4)) * np.exp(-x / tau)
    return out


def contact(seconds):
    n = max(span(seconds), 3)
    force = np.sin(np.pi * (np.arange(n) + 0.5) / n) ** 1.5
    return force / force.sum()


def thrust(seconds):
    n = max(span(seconds), 4)
    push = np.diff(np.concatenate([[0.0], contact(seconds), [0.0]]))
    return push * n


def unit(x):
    return x / np.sqrt(np.sum(x * x))


def jitter(amount):
    return 1 + rng.uniform(-amount, amount)


def paper(seconds=0.05, bright=1.0, tight=1.0):
    table = []
    for f in np.geomspace(420, 9500, 30):
        f *= jitter(0.06)
        tau = max(0.0065 * (1000 / f) ** 0.62, 0.0006) * tight
        table.append((f, tau, rng.uniform(0.3, 1.0) * (f / 2000) ** (0.35 * bright + 0.25)))
    return modes(seconds, table) / 6


BODY = [(104, 0.030, 1.0), (171, 0.024, 0.95), (246, 0.017, 0.8), (358, 0.012, 0.6), (512, 0.009, 0.45), (747, 0.006, 0.32), (1090, 0.0042, 0.2)]
RAIL = [(412, 0.016, 0.9), (873, 0.011, 0.8), (1420, 0.008, 0.6), (2210, 0.005, 0.42), (3340, 0.0032, 0.26)]
PACK = [(228, 0.014, 0.9), (397, 0.011, 0.8), (662, 0.008, 0.5), (1040, 0.005, 0.3)]
CUBE = [1.0, 1.24, 1.31, 1.38, 1.52, 1.69, 1.93, 2.2]


def thud(table, touch, seconds=0.2):
    moved = [(f * jitter(0.05), tau * jitter(0.12), g * jitter(0.25)) for f, tau, g in table]
    return unit(convolve(contact(touch), modes(seconds, moved)))


def slap(touch, bright=1.0, seconds=0.05):
    out = unit(convolve(contact(touch), paper(seconds, bright)))
    return unit(shape(add(out, unit(thrust(touch)), 0, 0.35), high(850 * bright**0.5)))


def friction(seconds, speed, bright=1.0, grain=2600):
    n = span(seconds)
    v = np.clip(speed(np.arange(n) / n), 0, None)
    hits = np.where(rng.random(n) < grain / RATE * v, rng.lognormal(0, 0.55, n), 0.0) * np.where(rng.random(n) < 0.5, -1, 1)
    grip = 1 + 0.55 * shape(rng.standard_normal(n), low(70)) * 14
    grains = convolve(hits * np.clip(grip, 0.25, 2.2), paper(0.02, bright, 0.45))[:n]
    hiss = rng.standard_normal(n)
    dark = shape(hiss, high(500), low(1900))
    light = shape(hiss, high(1500), low(5600 * bright))
    smooth = (dark * (1 - v) + light * v) * v**1.3
    return unit(unit(grains * v**0.6) + 0.55 * unit(smooth))


def released(peak=0.08):
    return lambda t: np.clip(t / peak, 0, 1) ** 0.8 * (1 - t) ** 1.7


def swell(center, width):
    return lambda t: np.exp(-(((t - center) / width) ** 2)) * np.clip(t / 0.06, 0, 1) * np.clip((1 - t) / 0.12, 0, 1)


def landing(weight=1.0, seconds=0.24):
    out = np.zeros(span(seconds))
    corners = np.sort(np.concatenate([[0.002], 0.002 + rng.uniform(0.003, 0.019, rng.integers(2, 4))]))
    for k, at in enumerate(corners):
        share = 1.0 if k == 0 else rng.uniform(0.35, 0.8)
        add(out, thud(BODY, rng.uniform(0.0016, 0.0026)), at, share * weight * 0.5)
        add(out, slap(rng.uniform(0.0003, 0.0006), 0.7), at, share * 0.8)
    add(out, friction(0.06, released(0.15), 0.8), corners[-1], 0.3)
    return out


def deal():
    out = np.zeros(span(0.2))
    add(out, slap(rng.uniform(0.00016, 0.0003), 1.2), 0.001, 0.6)
    add(out, slap(0.0005, 0.7), rng.uniform(0.007, 0.012), 0.24)
    add(out, friction(rng.uniform(0.12, 0.17), released(0.1), rng.uniform(0.9, 1.15)), 0.004, 0.42)
    add(out, thud(BODY, 0.0022), rng.uniform(0.02, 0.035), 0.1)
    return shape(out, low(8200))


def slide():
    seconds = rng.uniform(0.24, 0.31)
    out = np.zeros(span(seconds + 0.03))
    add(out, friction(seconds, released(rng.uniform(0.07, 0.14)), rng.uniform(0.85, 1.1)), 0.0)
    add(out, thud(BODY, 0.003), 0.012, 0.12)
    return shape(out, low(7600))


def place():
    return shape(landing(), low(6800))


def lift():
    out = np.zeros(span(0.11))
    add(out, friction(0.085, released(0.2), 0.9), 0.0, 0.6)
    add(out, slap(0.0006, 0.5), rng.uniform(0.012, 0.022), 0.4)
    return shape(out, low(6400))


def fan():
    out = np.zeros(span(0.46))
    add(out, friction(0.42, swell(0.42, 0.3), 0.85), 0.0, 0.35)
    times = 0.03 + 0.34 * np.sort(rng.beta(1.6, 1.6, 11))
    for at in times:
        add(out, slap(rng.uniform(0.0004, 0.0008), 0.6), at, rng.uniform(0.12, 0.34))
    return shape(out, low(6800))


def spread(events, seconds, voice, width):
    out = np.zeros((span(seconds), 2))
    for k, (at, gain) in enumerate(events):
        x = voice(k)
        pan = (width if k % 2 else -width) * jitter(0.4)
        add(out[:, 0], x, at, gain * (1 - pan))
        add(out[:, 1], x, at, gain * (1 + pan))
    return out


def releases(count, seconds, rate):
    grid = np.linspace(0, 1, 600)
    flow = np.cumsum(rate(grid))
    at = np.interp((np.arange(count) + 0.5) / count, flow / flow[-1], grid) * seconds
    return at + rng.uniform(-0.18, 0.18, count) * seconds / count


def riffle():
    count = int(rng.integers(42, 50))
    at = 0.012 + releases(count, 0.45, lambda t: 0.35 + np.sin(np.pi * np.clip(t, 0, 1) ** 0.85) ** 1.2)
    stock = [slap(rng.uniform(0.00016, 0.0003), 1.1, 0.03) for _ in range(12)]
    gains = [rng.uniform(0.55, 1.0) * (0.75 + 0.25 * np.sin(np.pi * k / count)) for k in range(count)]
    out = spread(list(zip(at, gains)), 0.56, lambda k: stock[int(rng.integers(12))], 0.24)
    bed = friction(0.5, swell(0.5, 0.3), 0.8)
    for c in range(2):
        add(out[:, c], bed, 0.0, 0.9)
        add(out[:, c], thud(BODY, 0.003), 0.45, 0.35)
    return shape(out, high(120), low(8200))


def bridge():
    count = int(rng.integers(38, 46))
    at = 0.01 + releases(count, 0.27, lambda t: 0.5 + 1.2 * t * (1.35 - t))
    stock = [slap(rng.uniform(0.0003, 0.0005), 0.8, 0.03) for _ in range(12)]
    gains = [rng.uniform(0.4, 0.8) * (1 - 0.35 * k / count) for k in range(count)]
    out = spread(list(zip(at, gains)), 0.42, lambda k: stock[int(rng.integers(12))], 0.18)
    air = shape(rng.standard_normal(span(0.32)), high(400), low(1700)) * np.hanning(span(0.32)) * 0.05
    for c in range(2):
        add(out[:, c], air)
        add(out[:, c], thud(PACK, 0.002), 0.285, 0.45)
    return shape(out, high(110), low(6400))


def square():
    out = np.zeros(span(0.24))
    for at, gain in ((0.002, 0.8), (rng.uniform(0.085, 0.105), 1.0)):
        add(out, thud(PACK, rng.uniform(0.0011, 0.0018)), at, gain)
        add(out, thud(BODY, 0.0024), at, gain * 0.4)
        for _ in range(4):
            add(out, slap(0.0005, 0.6), at + rng.uniform(0, 0.009), gain * 0.42)
    return shape(out, low(5600))


def gather():
    out = np.zeros(span(0.5))
    for k in range(4):
        add(out, friction(rng.uniform(0.26, 0.34), released(0.2), rng.uniform(0.75, 0.95)), 0.03 * k + rng.uniform(0, 0.012), 0.5)
        add(out, slap(0.0006, 0.5), 0.05 + 0.045 * k + rng.uniform(0, 0.02), 0.2)
    add(out, thud(BODY, 0.003), 0.33, 0.35)
    return shape(out, low(6400))


def cube(touch, size=0.046, seconds=0.03):
    base = 0.42 * 980 / size * jitter(0.04)
    table = [(base * r * jitter(0.012), 1 / (np.pi * base * r * 0.016), rng.uniform(0.3, 1.0)) for r in CUBE]
    ring = convolve(contact(touch), modes(seconds, table))
    return unit(add(unit(ring), unit(thrust(touch)), 0, 1.1))


def dice_dice():
    out = np.zeros(span(0.09))
    add(out, cube(rng.uniform(0.00016, 0.00026)), 0.001)
    if rng.random() < 0.6:
        add(out, cube(rng.uniform(0.0002, 0.0003)), rng.uniform(0.012, 0.03), rng.uniform(0.2, 0.45))
    add(out, thud(BODY, 0.0012), 0.002, 0.22)
    return shape(out, high(180), low(9500))


def dice_felt():
    out = np.zeros(span(0.22))
    add(out, thud(BODY, rng.uniform(0.0007, 0.0011)), 0.001, 0.8)
    add(out, thud(RAIL, 0.0005), 0.001, 0.55)
    add(out, cube(rng.uniform(0.0003, 0.0005)), 0.001, 0.9)
    add(out, thud(BODY, 0.0012), rng.uniform(0.014, 0.028), rng.uniform(0.2, 0.4))
    add(out, cube(0.0005), rng.uniform(0.014, 0.028), rng.uniform(0.12, 0.25))
    add(out, friction(0.05, released(0.2), 0.7), 0.006, 0.25)
    return shape(out, high(70), low(6800))


def dice_rail():
    out = np.zeros(span(0.18))
    for at, gain in ((0.001, 1.0), (rng.uniform(0.05, 0.075), rng.uniform(0.25, 0.4))):
        add(out, thud(RAIL, rng.uniform(0.0003, 0.0005)), at, gain)
        add(out, cube(rng.uniform(0.00025, 0.0004)), at, gain * 0.75)
    return shape(out, high(150), low(7000))


def dice_shake():
    out = np.zeros(span(0.34))
    beats = np.concatenate([rng.uniform(0.004, 0.05, 4), rng.uniform(0.09, 0.145, 5), rng.uniform(0.185, 0.245, 5)])
    for at in beats:
        add(out, cube(rng.uniform(0.0002, 0.0004)), at, rng.uniform(0.3, 0.9))
        add(out, thud(PACK, 0.0022), at, rng.uniform(0.1, 0.3))
    add(out, friction(0.28, swell(0.5, 0.35), 0.5), 0.0, 0.12)
    return shape(out, high(160), low(3400), bell(900, 4))


def knock():
    out = np.zeros(span(0.3))
    for at, gain in ((0.001, 1.0), (rng.uniform(0.13, 0.15), 0.72)):
        add(out, thud(BODY, rng.uniform(0.0016, 0.0022)), at, gain)
        add(out, thud(PACK, 0.0012), at, gain * 0.8)
        add(out, slap(0.0012, 0.2), at, gain * 0.25)
    return shape(out, low(3200))


ROOMS = {}


def room(channels, seconds=0.6):
    if channels not in ROOMS:
        dice = np.random.default_rng(77)
        x = clock(seconds)
        sides = []
        for _ in range(channels):
            tail = shape(dice.standard_normal(len(x)), high(250), low(4200)) * np.exp(-x / 0.09)
            tail += shape(dice.standard_normal(len(x)), high(200), low(1500)) * np.exp(-x / 0.14) * 0.8
            tail[: span(0.011)] = 0
            for at in dice.uniform(0.006, 0.034, 7):
                tail[span(at)] += dice.uniform(1.2, 3.2) * dice.choice([-1, 1])
            sides.append(shape(tail, low(5200)) / np.sqrt(np.sum(tail**2)))
        ROOMS[channels] = sides
    return ROOMS[channels]


def wet(x, channels, amount):
    sides = [np.pad(x, (0, len(r) - 1)) + convolve(x, r) * amount for r in room(channels)]
    return sides[0] if channels == 1 else np.stack(sides, axis=1)


def note(f, seconds, touch=1.0, wood=0.4, steel=0.25):
    x = clock(seconds)
    out = np.zeros(len(x))
    warm = 0.62 * (F4 / f) ** 0.45
    for k in range(1, 9):
        partial = f * k * np.sqrt(1 + 0.00045 * k * k)
        gain = k**-2.1 * np.exp(-((partial / (2300 + 1500 * touch)) ** 2))
        beat = rng.uniform(0.1, 0.5)
        for detune in (-beat, beat):
            out += 0.5 * gain * np.sin(TAU * (partial + detune) * x) * np.exp(-x / (warm / (1 + 0.35 * (k - 1))))
    out *= 0.6 + 0.9 * np.exp(-x / 0.06)
    for ratio, tau, gain in ((1, 0.2, 1.0), (3.93, 0.055, 0.22), (9.4, 0.018, 0.05)):
        out += wood * gain * np.sin(TAU * f * ratio * x) * np.exp(-x / (tau * (F5 / f) ** 0.5))
    for ratio, tau, gain in ((2.0, 0.5, 0.5), (5.42, 0.1, 0.12)):
        if f * ratio < 9000:
            out += steel * gain * np.sin(TAU * f * ratio * x) * np.exp(-x / tau)
    out *= 1 - np.exp(-x / 0.0022)
    add(out, thud(PACK, 0.003, 0.08), 0, 0.12 * touch)
    return out * (1 - np.clip((x - seconds + 0.12) / 0.12, 0, 1)) ** 2


def tune(notes, seconds, channels=1, amount=0.11, loose=0.006, **voice):
    dry = np.zeros(span(seconds))
    for f, at, gain in notes:
        length = max(seconds - at, 0.15)
        touch = np.clip(gain * jitter(0.18), 0.2, 1.3)
        add(dry, note(f * 2 ** (rng.uniform(-2, 2) / 1200), length, touch, **voice), at + (rng.uniform(0, loose) if at else 0), gain * jitter(0.08))
    return shape(wet(dry, channels, amount), high(90), low(7500))


def tap():
    out = np.zeros(span(0.09))
    add(out, thud([(F5, 0.010, 1.0), (1490, 0.006, 0.45), (2480, 0.003, 0.2)], rng.uniform(0.0005, 0.0008), 0.08), 0.0008)
    add(out, thud(PACK, 0.0015, 0.08), 0.0008, 0.4)
    return shape(out, low(5200))


def toggle():
    out = np.zeros(span(0.13))
    for at, f, gain in ((0.0008, F5, 0.6), (rng.uniform(0.03, 0.036), C6, 1.0)):
        add(out, thud([(f, 0.011, 1.0), (f * 2.4, 0.005, 0.4)], rng.uniform(0.0004, 0.0006), 0.09), at, gain)
    add(out, thud(PACK, 0.0015, 0.08), 0.0008, 0.3)
    return shape(out, low(5600))


def sheet(rise):
    seconds = 0.24
    n = span(seconds)
    t = np.arange(n) / n
    grain = rng.standard_normal(n)
    dark, light = shape(grain, high(300), low(900)), shape(grain, high(900), low(3000))
    way = t if rise else 1 - t
    out = np.zeros(span(0.3))
    add(out, (dark * (1 - way) + light * way) * np.sin(np.pi * t**0.7) ** 2, 0, 0.35)
    add(out, thud(PACK, 0.003, 0.08), 0.01 if rise else 0.16, 0.5)
    return out


def open_sheet():
    return sheet(True)


def close_sheet():
    return sheet(False)


def tick():
    out = np.zeros(span(0.12))
    add(out, thud([(C5, 0.016, 1.0), (C5 * 2.71, 0.008, 0.4), (C5 * 5.1, 0.004, 0.15)], 0.0006, 0.11), 0.001)
    return shape(out, low(4800))


def turn():
    return tune([(C5, 0, 0.75), (F5, 0.105, 0.85)], 0.75)


def bid():
    return tune([(A4, 0, 0.8), (C5, 0.022, 0.55)], 0.42, wood=0.9, steel=0.08)


def trick():
    return tune([(A4, 0, 0.6), (C5, 0.075, 0.65), (F5, 0.15, 0.6)], 0.8)


def trump():
    return tune([(F4, 0, 0.8), (C5, 0.06, 0.7), (F5, 0.12, 0.75), (A5, 0.2, 0.7)], 1.15)


def nil():
    return tune([(D4, 0, 0.7), (A4, 0.14, 0.7), (D5, 0.28, 0.6), (G5, 0.46, 0.45)], 1.25, steel=0.45)


def bust():
    return tune([(D4, 0, 0.9), (C4, 0.15, 0.8), (BB3, 0.31, 0.95)], 1.0, wood=0.8, steel=0.05)


def invite():
    return tune([(F5, 0, 0.7), (A5, 0.13, 0.7), (C6, 0.26, 0.75), (A5, 0.52, 0.45), (C6, 0.65, 0.5)], 1.3)


def message():
    return tune([(D5, 0, 0.7), (G5, 0.07, 0.75)], 0.42, wood=0.9, steel=0.1)


def react():
    return tune([(F5, 0, 0.6), (C6, 0.045, 0.7)], 0.36, wood=1.0, steel=0.05)


def hand_won():
    return tune([(F4, 0, 0.75), (A4, 0.1, 0.7), (C5, 0.2, 0.75), (F5, 0.32, 0.85)], 1.5)


def hand_lost():
    return tune([(A4, 0, 0.75), (G4, 0.17, 0.7), (D4, 0.36, 0.8)], 1.4, steel=0.1)


def match_won():
    line = [(F4, 0, 0.75), (A4, 0.13, 0.7), (C5, 0.26, 0.75), (F5, 0.39, 0.8), (A5, 0.58, 0.85), (F3, 0.8, 0.8), (C5, 0.81, 0.6), (G5, 0.83, 0.6), (A5, 0.85, 0.7), (C6, 0.88, 0.7)]
    return tune(line, 2.9, 2, 0.15)


def match_lost():
    return tune([(D5, 0, 0.7), (C5, 0.22, 0.7), (A4, 0.46, 0.75), (F4, 0.76, 0.7), (F3, 1.08, 0.7), (C4, 1.1, 0.6), (A4, 1.13, 0.55)], 2.7, 2, 0.15, steel=0.12)


SOUNDS = {
    "deal": (deal, 8, -33),
    "slide": (slide, 8, -31),
    "place": (place, 8, -29),
    "lift": (lift, 6, -36),
    "fan": (fan, 6, -32),
    "riffle": (riffle, 6, -28),
    "bridge": (bridge, 6, -29),
    "square": (square, 6, -29),
    "gather": (gather, 6, -31),
    "dice_felt": (dice_felt, 10, -27),
    "dice_dice": (dice_dice, 8, -33),
    "dice_rail": (dice_rail, 6, -29),
    "dice_shake": (dice_shake, 6, -29),
    "knock": (knock, 6, -29),
    "tap": (tap, 6, -34),
    "toggle": (toggle, 6, -34),
    "open": (open_sheet, 6, -36),
    "close": (close_sheet, 6, -37),
    "tick": (tick, 6, -32),
    "turn": (turn, 6, -29),
    "bid": (bid, 6, -30),
    "trick": (trick, 6, -30),
    "trump": (trump, 3, -27),
    "nil": (nil, 2, -27),
    "bust": (bust, 3, -27),
    "invite": (invite, 2, -26),
    "message": (message, 6, -30),
    "react": (react, 6, -31),
    "hand_won": (hand_won, 2, -26),
    "hand_lost": (hand_lost, 2, -27),
    "match_won": (match_won, 1, -23),
    "match_lost": (match_lost, 1, -24),
}
FIRE = -40


def finish(x, target):
    x = shape(x, high(45))
    level = np.abs(x) if x.ndim == 1 else np.abs(x).max(axis=1)
    x = x[: np.nonzero(level > level.max() * 10 ** (-46 / 20))[0][-1] + 1]
    rise, fall = span(0.0006), min(span(0.08), len(x) // 4)
    ends = np.ones(len(x))
    ends[:rise] = np.linspace(0, 1, rise)
    ends[-fall:] = 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, fall))
    x = x * (ends if x.ndim == 1 else ends[:, None])
    for _ in range(4):
        x = x * 10 ** ((target - momentary(x)) / 20)
        top = np.max(np.abs(x))
        if top <= CEILING:
            break
        x = CEILING * np.tanh(x / CEILING * 1.02)
    x = x * min(1.0, CEILING / np.max(np.abs(x)))
    window = np.hanning(len(x)) if x.ndim == 1 else np.hanning(len(x))[:, None]
    x = x - window * x.sum(axis=0) / window.sum()
    x[0] = x[-1] = 0
    return x


def around(to, x, at, gain):
    np.add.at(to, (span(at) + np.arange(len(x))) % len(to), x * gain)


def fire():
    n = FIRE_SECONDS * RATE
    hz = np.fft.rfftfreq(n, 1 / RATE)

    def hum(tilt, *filters):
        f = np.fft.rfft(rng.standard_normal(n)) * np.maximum(hz, 30) ** -tilt
        for h in filters:
            f = f * h(hz)
        x = np.fft.irfft(f, n)
        return x / x.std()

    def drift(cut):
        f = np.fft.rfft(rng.standard_normal(n)) * (hz < cut)
        f[0] = 0
        x = np.fft.irfft(f, n)
        return x / x.std()

    both = []
    shared = hum(0.8, high(70), low(420))
    flame = hum(0.5, high(110), low(650)) * np.clip(1 + 0.35 * drift(3) + 0.3 * drift(0.2), 0.2, 2.4)
    for _ in range(2):
        both.append(0.55 * shared + 0.45 * hum(0.8, high(70), low(900)) + 0.8 * flame + 0.035 * hum(0, high(900), low(3800)))
    snaps = np.zeros((n, 2))
    heat = np.clip(1 + 0.8 * drift(0.12), 0.15, 3)
    at = 0.0
    while at < FIRE_SECONDS:
        at += rng.exponential(0.34 / heat[min(span(at), n - 1)])
        for k in range(1 + rng.poisson(0.7)):
            f = rng.uniform(700, 3800)
            table = [(f * r, rng.uniform(0.0006, 0.003), rng.uniform(0.3, 1)) for r in (1, 1.47, 2.09)]
            x = convolve(contact(rng.uniform(0.0002, 0.0007)), modes(0.02, table))
            size = min(rng.lognormal(0, 0.75), 3.0)
            pan = rng.normal(0.12, 0.1)
            when = (at + k * rng.uniform(0.01, 0.06)) % FIRE_SECONDS
            around(snaps[:, 0], x, when, size * (1 - pan))
            around(snaps[:, 1], x, when, size * (1 + pan))
    sound = np.stack(both, axis=1)
    sound *= 0.012 / sound.std()
    snaps = shape(snaps, high(400), low(4200), ring=True)
    beats = np.zeros((n, 2))
    for second in range(FIRE_SECONDS):
        f = 1720 if second % 2 else 1510
        x = convolve(contact(0.0005), modes(0.05, [(f, 0.006, 1.0), (f * 1.62, 0.004, 0.5), (430, 0.012, 0.5)]))
        around(beats[:, 0], x, second + 0.4, 1.12)
        around(beats[:, 1], x, second + 0.4, 0.88)
    beats = shape(beats, low(2300), ring=True)
    dry = snaps * 0.05 / np.abs(snaps).max() + beats * 0.0042 / np.abs(beats).max()
    out = sound
    for c in range(2):
        tail = np.fft.irfft(np.fft.rfft(dry[:, c]) * np.fft.rfft(room(2)[c], n), n)
        out[:, c] += 0.75 * dry[:, c] + 0.5 * tail
    out *= 10 ** ((FIRE - integrated(out)) / 20)
    jump = np.abs(out).sum(axis=1) + np.abs(np.roll(out, 1, axis=0)).sum(axis=1)
    return np.roll(out, -int(np.argmin(jump)), axis=0)


def main():
    global rng
    OUT.mkdir(parents=True, exist_ok=True)
    made = set()
    for name, (make, count, target) in SOUNDS.items():
        for i in range(count):
            rng = np.random.default_rng([zlib.crc32(name.encode()), i])
            write(OUT / f"{name}_{i}.wav", finish(make(), target))
            made.add(f"{name}_{i}.wav")
    rng = np.random.default_rng(2026)
    with tempfile.TemporaryDirectory() as spare:
        raw = Path(spare) / "fire.wav"
        write(raw, fire())
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", raw, "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact", "-c:a", "libvorbis", "-q:a", "0", OUT / "fire.ogg"], check=True)
    for old in OUT.glob("*.wav"):
        if old.name not in made:
            old.unlink()
            old.with_name(old.name + ".import").unlink(missing_ok=True)
    levels = {name: {"count": count, "loudness": target} for name, (_, count, target) in SOUNDS.items()}
    (GAME / "dev" / "sounds.json").write_text(json.dumps({"sounds": levels, "fire": FIRE}, indent="\t") + "\n")


if __name__ == "__main__":
    main()
