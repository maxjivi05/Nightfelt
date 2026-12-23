import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from audio import RATE, centroid, crest, decay, momentary, peak, read, stereo

SOUNDS = Path(__file__).resolve().parents[2] / "game" / "sounds"
WIDE, TALL, FLAT = 340, 150, 60


def spectrogram(x):
    size, hop = 1024, max(1, (len(x) + 1024) // WIDE)
    x = np.pad(x, (size // 2, size))
    rows = np.stack([x[i : i + size] * np.hanning(size) for i in range(0, len(x) - size, hop)][:WIDE])
    power = 20 * np.log10(np.abs(np.fft.rfft(rows, 4096)) + 1e-9)
    hz = np.geomspace(60, 20000, TALL)[::-1]
    picked = power[:, np.minimum((hz * 4096 / RATE).astype(int), 2048)].T
    lit = np.clip((picked - picked.max() + 72) / 72, 0, 1)
    return Image.fromarray(np.stack([lit**0.7 * 255, lit**1.6 * 255, np.sin(lit * np.pi) * 140], axis=-1).astype(np.uint8))


def picture(name, x):
    x = stereo(x).mean(axis=1)
    out = Image.new("RGB", (WIDE, TALL + FLAT + 16), (12, 14, 20))
    pen = ImageDraw.Draw(out)
    pen.text((4, 2), f"{name}  {len(x) / RATE * 1000:.0f} ms", fill=(235, 228, 210))
    top = np.abs(x).max()
    edges = np.linspace(0, len(x), WIDE + 1).astype(int)
    for i in range(WIDE):
        part = x[edges[i] : max(edges[i + 1], edges[i] + 1)] / top
        pen.line([(i, 16 + FLAT / 2 * (1 - part.max())), (i, 16 + FLAT / 2 * (1 - part.min()))], fill=(214, 168, 84))
    out.paste(spectrogram(x), (0, 16 + FLAT))
    return out


def main():
    groups = {}
    for path in sorted(SOUNDS.glob("*.wav")):
        groups.setdefault(path.stem.rsplit("_", 1)[0], []).append(path)
    print("sound        n    ms  loudness   peak  crest  centroid  -20 dB ms  offset")
    tiles = []
    for name, paths in groups.items():
        all = [read(p) for p in paths]
        mean = lambda f: np.mean([f(x) for x in all])
        print(f"{name:11} {len(all):2} {mean(len) / RATE * 1000:5.0f} {mean(momentary):9.1f} {max(peak(x) for x in all):6.1f} {mean(crest):6.1f} {mean(centroid):9.0f} {mean(decay) * 1000:10.0f}  {max(abs(x.mean()) for x in all):.5f}")
        tiles += [picture(p.stem, x) for p, x in list(zip(paths, all))[:2]]
    if len(sys.argv) > 1:
        across = 6
        step = (WIDE + 6, tiles[0].height + 6)
        sheet = Image.new("RGB", (across * step[0], -(-len(tiles) // across) * step[1]))
        for i, tile in enumerate(tiles):
            sheet.paste(tile, (i % across * step[0], i // across * step[1]))
        sheet.save(sys.argv[1])


if __name__ == "__main__":
    main()
