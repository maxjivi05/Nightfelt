import io
import math
import sys
from pathlib import Path

import cairosvg
import numpy as np
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
COURTS = Path(__file__).resolve().parent / "courts"
OUT = ROOT / "build" / "cards"
W, H = 630, 880
SIZES = {"std": (512, 716), "hi": (896, 1252)}

PAPER = "#f7f2e7"
INK = "#17181f"
RED = "#ab1f2d"
NAVY = "#27406c"
GOLD = "#c9993f"
SUIT_INK = {"clubs": INK, "diamonds": RED, "hearts": RED, "spades": INK}

fonts = {}


def font(weight, optical):
    key = (weight, optical)
    if key not in fonts:
        f = TTFont(ROOT / "game/fonts/BodoniModa.ttf")
        fonts[key] = instantiateVariableFont(f, {"wght": weight, "opsz": optical})
    return fonts[key]


def text(s, x, y, size, fill, weight=700, optical=11, anchor="middle", track=0.0, extra=""):
    f = font(weight, optical)
    glyphs = f.getGlyphSet()
    cmap = f.getBestCmap()
    scale = size / f["head"].unitsPerEm
    pen_x = 0
    parts = []
    for ch in s:
        g = cmap[ord(ch)]
        pen = SVGPathPen(glyphs)
        glyphs[g].draw(pen)
        parts.append((pen_x, pen.getCommands()))
        pen_x += glyphs[g].width + track * f["head"].unitsPerEm
    pen_x -= track * f["head"].unitsPerEm
    shift = {"middle": -pen_x / 2, "start": 0, "end": -pen_x}[anchor]
    body = "".join(f'<path transform="translate({px:.1f} 0)" d="{d}"/>' for px, d in parts)
    return f'<g fill="{fill}" transform="translate({x} {y}) scale({scale:.6f} {-scale:.6f}) translate({shift:.1f} 0)" {extra}>{body}</g>'


PIPS = {
    "hearts": "M0 48 C-8 36 -46 12 -46 -16 C-46 -36 -32 -46 -20 -46 C-9 -46 -2 -38 0 -28 C2 -38 9 -46 20 -46 C32 -46 46 -36 46 -16 C46 12 8 36 0 48 Z",
    "diamonds": "M0 -52 C8 -32 22 -14 38 0 C22 14 8 32 0 52 C-8 32 -22 14 -38 0 C-22 -14 -8 -32 0 -52 Z",
    "spades": "M0 -50 C8 -34 46 -10 46 16 C46 32 34 40 23 40 C14 40 7 35 4 28 C5 40 10 47 18 52 L-18 52 C-10 47 -5 40 -4 28 C-7 35 -14 40 -23 40 C-34 40 -46 32 -46 16 C-46 -10 -8 -34 0 -50 Z",
    "clubs": "M0 -50 C13 -50 23 -40 23 -28 C23 -20 19 -13 13 -8 C17 -10 21 -11 25 -11 C38 -11 47 -1 47 11 C47 24 37 34 25 34 C15 34 8 29 4 21 C5 36 9 46 19 52 L-19 52 C-9 46 -5 36 -4 21 C-8 29 -15 34 -25 34 C-37 34 -47 24 -47 11 C-47 -1 -38 -11 -25 -11 C-21 -11 -17 -10 -13 -8 C-19 -13 -23 -20 -23 -28 C-23 -40 -13 -50 0 -50 Z",
    "berry": "M0 -8 C16 -8 28 5 28 20 C28 36 16 48 0 48 C-16 48 -28 36 -28 20 C-28 5 -16 -8 0 -8 Z M-2 -10 C-4 -26 2 -40 16 -50 L22 -44 C10 -36 5 -25 5 -10 Z M10 -30 C22 -36 38 -32 46 -20 C32 -14 18 -18 10 -30 Z",
    "leaf": "M0 -52 C26 -34 38 -10 30 12 C25 27 13 34 3 36 L3 52 L-3 52 L-3 36 C-13 34 -25 27 -30 12 C-38 -10 -26 -34 0 -52 Z M-2 -30 L-2 28 L2 28 L2 -30 Z",
    "sun": "M" + " L".join(
        f"{(50 if i % 2 == 0 else 31) * math.sin(i * math.pi / 12):.2f} {-(50 if i % 2 == 0 else 31) * math.cos(i * math.pi / 12):.2f}" for i in range(24)) + " Z M0 -20 A20 20 0 1 0 0.01 -20 Z",
    "feather": "M30 -52 C38 -24 30 4 6 24 L-12 38 L-22 54 L-28 50 L-17 34 C-24 6 -8 -30 30 -52 Z M22 -38 C6 -20 -6 2 -13 30 C2 8 14 -14 22 -38 Z",
}


def pip(kind, x, y, size, fill, flip=False, extra=""):
    s = size / 100
    r = ' rotate(180)' if flip else ""
    return f'<path d="{PIPS[kind]}" fill="{fill}" fill-rule="evenodd" transform="translate({x} {y}){r} scale({s:.4f})" {extra}/>'


def mirrored(body):
    return body + f'<g transform="rotate(180 {W/2} {H/2})">{body}</g>'


def corner(label, kind, ink, size=124):
    track = -0.09 if len(label) > 1 else 0
    wide = size * (0.8 if len(label) > 1 else 1)
    return text(label, 64, 120, wide if len(label) == 1 else size * 0.86, ink, 700, 11, track=track) + pip(kind, 64, 188, 60, ink)


def frame(ink=GOLD, inset=20, r=30, width=2.6):
    return f'<rect x="{inset}" y="{inset}" width="{W-2*inset}" height="{H-2*inset}" rx="{r}" fill="none" stroke="{ink}" stroke-width="{width}"/>'


LAYOUT = {
    2: [(0, 0), (0, 6)],
    3: [(0, 0), (0, 3), (0, 6)],
    4: [(-1, 0), (1, 0), (-1, 6), (1, 6)],
    5: [(-1, 0), (1, 0), (0, 3), (-1, 6), (1, 6)],
    6: [(-1, 0), (1, 0), (-1, 3), (1, 3), (-1, 6), (1, 6)],
    7: [(-1, 0), (1, 0), (0, 1.5), (-1, 3), (1, 3), (-1, 6), (1, 6)],
    8: [(-1, 0), (1, 0), (0, 1.5), (-1, 3), (1, 3), (0, 4.5), (-1, 6), (1, 6)],
    9: [(-1, 0), (1, 0), (-1, 2), (1, 2), (0, 3), (-1, 4), (1, 4), (-1, 6), (1, 6)],
    10: [(-1, 0), (1, 0), (0, 1), (-1, 2), (1, 2), (-1, 4), (1, 4), (0, 5), (-1, 6), (1, 6)],
}


def number_card(suit, rank):
    ink = SUIT_INK[suit]
    body = mirrored(corner(str(rank), suit, ink))
    for col, row in LAYOUT[rank]:
        y = 170 + row * 90
        body += pip(suit, W / 2 + col * 104, y, 112, ink, flip=row > 3)
    return body


def ace(suit):
    ink = SUIT_INK[suit]
    c = f"translate({W/2} {H/2})"
    rays = "".join(
        f'<line x1="0" y1="-168" x2="0" y2="{-206 if i % 2 else -224}" stroke="{GOLD}" stroke-width="{2.4 if i % 2 else 4}" stroke-linecap="round" transform="rotate({i*7.5})"/>'
        for i in range(48))
    ring = f'<circle r="156" fill="none" stroke="{GOLD}" stroke-width="5"/><circle r="146" fill="none" stroke="{ink}" stroke-width="1.6"/>'
    return mirrored(corner("A", suit, ink)) + f'<g transform="{c}">{rays}{ring}</g>' + pip(suit, W / 2, H / 2, 208, ink)


SOURCE = np.array([[0, 0, 0], [85, 85, 170], [255, 85, 85], [255, 255, 85], [255, 255, 255]], float)


def rgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (1, 3, 5)], float)


def court(suit, rank, size):
    name = {"J": "jack", "Q": "queen", "K": "king"}[rank]
    scale = 3
    raw = cairosvg.svg2png(url=str(COURTS / f"English_pattern_{name}_of_{suit}.svg"), output_width=360 * scale)
    im = np.asarray(Image.open(io.BytesIO(raw)).convert("RGBA")).astype(float)
    a = im[..., 3:] / 255
    px = im[..., :3] * a + 255 * (1 - a)
    index = np.argmin(((px[:, :, None, :] - SOURCE) ** 2).sum(-1), -1)
    s = scale
    index[: 141 * s, : 46 * s] = 4
    index[(540 - 141) * s:, (360 - 46) * s:] = 4
    pw, ph = 62 * s, 122 * s
    index[27 * s:ph + 24 * s, 25 * s:pw + 60 * s] = np.where(
        flood(index, s), 4, index[27 * s:ph + 24 * s, 25 * s:pw + 60 * s])
    rot = index[::-1, ::-1].copy()
    region = (slice(27 * s, ph + 24 * s), slice(25 * s, pw + 60 * s))
    rot[region] = index[region]
    half = index.shape[0] // 2
    clean = index.copy()
    clean[region] = index[region]
    back = clean[::-1, ::-1]
    clean[half:] = back[half:]
    clean = clean[32 * s: (540 - 32) * s, 31 * s: (360 - 31) * s]
    accent = [INK, NAVY, RED, GOLD, PAPER]
    color = np.stack([rgb(c) for c in accent])[clean]
    foil = (clean == 3).astype(float) * 255
    tw, th = size
    k = tw / W
    box = (int(116 * k), int(122 * k), int((W - 116) * k), int((H - 122) * k))
    dim = (box[2] - box[0], box[3] - box[1])
    ci = Image.fromarray(color.astype(np.uint8)).resize(dim, Image.LANCZOS)
    fi = Image.fromarray(foil.astype(np.uint8)).resize(dim, Image.LANCZOS)
    return ci, fi, box


def flood(index, s):
    region = index[27 * s:(122 + 24) * s, 25 * s:(62 + 60) * s]
    out = np.zeros(region.shape, bool)
    h, w = region.shape
    target = (region == 2) | (region == 0)
    seen = np.zeros_like(out)
    seeds = [(y, x) for y in range(int(8 * s), int(100 * s), 4) for x in range(int(14 * s), int(54 * s), 4) if target[y, x]]
    seed = min(seeds, key=lambda p: abs(p[0] - 58 * s) + abs(p[1] - 34 * s)) if seeds else None
    if seed is None:
        return out
    kind = region[seed]
    same = region == kind
    stack = [seed]
    while stack:
        y, x = stack.pop()
        if y < 0 or x < 0 or y >= h or x >= w or seen[y, x] or not same[y, x]:
            continue
        seen[y, x] = True
        stack.extend(((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)))
    grown = Image.fromarray(seen.astype(np.uint8) * 255).filter(ImageFilter.MaxFilter(5))
    return np.asarray(grown) > 0


BB = [("berry", "#a8242f"), ("leaf", "#1f6b4a"), ("sun", "#b07a14"), ("feather", "#28508c")]
BIRD = ("M-176 58 C-150 40 -128 20 -104 -8 C-72 -46 -34 -70 6 -76 C12 -108 40 -130 74 -126 C98 -123 114 -108 120 -90 "
        "L160 -78 L122 -68 C122 -34 108 2 82 30 C52 62 8 80 -40 78 C-70 77 -96 80 -124 92 L-196 122 L-206 108 L-160 74 Z")
WING = "M40 -40 C10 -46 -30 -28 -62 2 C-84 24 -104 44 -132 60 C-96 62 -50 58 -14 42 C18 28 40 0 40 -40 Z"


def bird_art(scale, x, y, body, wing, eye):
    return (f'<g transform="translate({x} {y}) scale({scale})"><path d="{BIRD}" fill="{body}"/>'
            f'<path d="{WING}" fill="none" stroke="{wing}" stroke-width="4"/>'
            + "".join(f'<path d="M{26-i*22} {-24+i*9} C{0-i*22} {-6+i*10} {-34-i*20} {18+i*8} {-66-i*18} {36+i*6}" fill="none" stroke="{wing}" stroke-width="2.6"/>' for i in range(4))
            + f'<circle cx="84" cy="-94" r="8.5" fill="{GOLD}"/><circle cx="85" cy="-94" r="4" fill="{eye}"/>'
              f'<path d="M118 -92 L162 -78 L122 -66 Z" fill="{GOLD}"/>'
              f'<path d="M8 74 L2 112 M34 66 L34 108" stroke="{GOLD}" stroke-width="6" stroke-linecap="round"/></g>')


def bb_card(color, number):
    kind, ink = BB[color]
    label = str(number)
    body = mirrored(corner(label, kind, ink))
    cx, cy = W / 2, H / 2
    worth = {5: 5, 10: 10, 14: 10, 1: 15}.get(number)
    petals = "".join(
        f'<path d="M0 -206 C16 -186 16 -168 0 -152 C-16 -168 -16 -186 0 -206 Z" fill="none" stroke="{ink}" stroke-width="2.4" transform="rotate({i*22.5})"/>' for i in range(16))
    body += f'<g transform="translate({cx} {cy})">'
    if worth:
        body += f'<circle r="214" fill="none" stroke="{GOLD}" stroke-width="7"/>'
        body += "".join(f'<path d="M0 -206 C16 -186 16 -168 0 -152 C-16 -168 -16 -186 0 -206 Z" fill="{GOLD}" transform="rotate({i*22.5})"/>' for i in range(16))
    else:
        body += petals
    body += f'<circle r="140" fill="{ink}"/><circle r="130" fill="none" stroke="{PAPER}" stroke-width="2"/></g>'
    body += text(label, cx, cy + 66, 196, PAPER, 700, 28, track=-0.03 if len(label) > 1 else 0)
    for sy, flip in ((-1, False), (1, True)):
        body += pip(kind, cx, cy + sy * 288, 78, ink, flip)
    return body


def bird_card():
    cx, cy = W / 2, H / 2
    stars = [(150, 190, 5), (470, 150, 4), (520, 300, 6), (120, 360, 4), (210, 120, 3), (420, 250, 3), (540, 480, 4), (90, 520, 5)]
    body = f'<rect x="30" y="30" width="{W-60}" height="{H-60}" rx="26" fill="#141d33"/>'
    body += f'<circle cx="{cx+34}" cy="{cy-70}" r="176" fill="{GOLD}"/><circle cx="{cx+92}" cy="{cy-104}" r="150" fill="#141d33"/>'
    body += "".join(f'<path d="M0 {-r*2.4} L{r*.5} {-r*.5} L{r*2.4} 0 L{r*.5} {r*.5} L0 {r*2.4} L{-r*.5} {r*.5} L{-r*2.4} 0 L{-r*.5} {-r*.5} Z" fill="{GOLD}" transform="translate({x} {y})"/>' for x, y, r in stars)
    body += f'<path d="M30 640 C140 600 260 622 360 600 C450 580 540 590 {W-30} 556 L{W-30} 572 C540 606 460 600 366 620 C262 642 150 622 30 664 Z" fill="{GOLD}"/>'
    for x, y, r in ((150, 612, -34), (232, 622, 150), (450, 586, -26), (520, 584, 156), (96, 636, 140)):
        body += f'<path d="M0 0 C10 -26 34 -40 62 -40 C54 -14 32 4 0 0 Z" fill="{GOLD}" transform="translate({x} {y}) rotate({r})"/>'
    body += bird_art(1.16, cx - 6, 490, "#05070d", "#3f5688", "#05070d")
    body += text("BLACKBIRD", cx, 770, 58, GOLD, 600, 28, track=0.12)
    body += f'<rect x="42" y="42" width="{W-84}" height="{H-84}" rx="18" fill="none" stroke="{GOLD}" stroke-width="3"/>'
    body += text("20", 88, 122, 72, GOLD, 700, 11)
    return body


def joker_card(red):
    ink = RED if red else INK
    cx, cy = W / 2, H / 2
    body = ""
    letters = "JOKER"
    for i, ch in enumerate(letters):
        body += text(ch, 70, 104 + i * 58, 62, ink, 700, 11)
    body = mirrored(body)
    body += f'<g transform="translate({cx} {cy})"><g>'
    for i in range(24):
        body += f'<path d="M0 -40 L17 -214 L0 -246 L-17 -214 Z" fill="{GOLD if i % 2 else ink}" transform="rotate({i*15})"/>'
    body += f'</g><circle r="112" fill="{PAPER}"/><circle r="104" fill="none" stroke="{GOLD}" stroke-width="5"/></g>'
    body += (f'<g transform="translate({cx} {cy+14})">'
             f'<path d="M-58 34 C-62 -6 -84 -30 -82 -52 C-58 -56 -36 -44 -24 -22 C-20 -50 -10 -72 0 -84 C10 -72 20 -50 24 -22 C36 -44 58 -56 82 -52 C84 -30 62 -6 58 34 Z" fill="{ink}"/>'
             f'<path d="M-60 40 L60 40 L56 58 L-56 58 Z" fill="{GOLD}"/>'
             f'<circle cx="-84" cy="-56" r="11" fill="{GOLD}"/><circle cx="0" cy="-90" r="11" fill="{GOLD}"/><circle cx="84" cy="-56" r="11" fill="{GOLD}"/></g>')
    return body


BACKS = {"midnight": ("#1c3473", "#456bbd"), "claret": ("#751527", "#b13d52"), "moss": ("#165240", "#378a70"), "ivory": ("#efe7d6", "#cbbd9f")}


def back(name):
    base, line = BACKS[name]
    cx, cy = W / 2, H / 2
    body = f'<rect x="26" y="26" width="{W-52}" height="{H-52}" rx="26" fill="{base}"/><clipPath id="c"><rect x="44" y="44" width="{W-88}" height="{H-88}" rx="14"/></clipPath><g clip-path="url(#c)">'
    step = 52
    for row in range(-1, 20):
        for col in range(-1, 14):
            x = col * step + (step / 2 if row % 2 else 0) + 28
            y = row * step * 0.9
            for r in (24, 17, 10):
                body += f'<path d="M{x-r*1.08:.1f} {y:.1f} A{r*1.08:.1f} {r*1.08:.1f} 0 0 1 {x+r*1.08:.1f} {y:.1f}" fill="none" stroke="{line}" stroke-width="2.4"/>'
            body += f'<circle cx="{x:.1f}" cy="{y-2:.1f}" r="2.6" fill="{GOLD}"/>'
    body += "</g>"
    body += f'<rect x="44" y="44" width="{W-88}" height="{H-88}" rx="14" fill="none" stroke="{GOLD}" stroke-width="4"/>'
    m = f'<g transform="translate({cx} {cy})"><path d="M0 -190 C70 -150 124 -80 124 0 C124 80 70 150 0 190 C-70 150 -124 80 -124 0 C-124 -80 -70 -150 0 -190 Z" fill="{base}" stroke="{GOLD}" stroke-width="5"/>'
    m += f'<path d="M0 -168 C60 -132 106 -70 106 0 C106 70 60 132 0 168 C-60 132 -106 70 -106 0 C-106 -70 -60 -132 0 -168 Z" fill="none" stroke="{GOLD}" stroke-width="1.8"/>'
    for i in range(16):
        long = i % 4 == 0
        reach = 86 if long else 62 if i % 2 == 0 else 40
        m += f'<path d="M0 {-reach} L{9 if long else 6} -16 L0 0 L{-9 if long else -6} -16 Z" fill="{GOLD}" transform="rotate({i*22.5})"/>'
    m += f'<circle r="15" fill="{base}" stroke="{GOLD}" stroke-width="4"/>'
    m += "".join(f'<path d="M0 -9 L2.4 -2.4 L9 0 L2.4 2.4 L0 9 L-2.4 2.4 L-9 0 L-2.4 -2.4 Z" fill="{GOLD}" transform="translate({x} {y}) scale({s})"/>' for x, y, s in ((0, -124, 1.6), (0, 124, 1.6)))
    return body + m + "</g>"


def star(x, y, r, fill=GOLD):
    return f'<path d="M0 -9 L2.2 -2.2 L9 0 L2.2 2.2 L0 9 L-2.2 2.2 L-9 0 L-2.2 -2.2 Z" fill="{fill}" transform="translate({x} {y}) scale({r})"/>'


def burst(n, inner, outer, outer2, width=4):
    return "".join(f'<line x1="0" y1="{-inner}" x2="0" y2="{-(outer if i % 2 else outer2)}" stroke="{GOLD}" stroke-width="{width if i % 2 == 0 else width*0.55}" stroke-linecap="round" transform="rotate({i*360/n})"/>' for i in range(n))


def small_card(x, y, angle, kind, ink, scale=1.0):
    return (f'<g transform="translate({x} {y}) rotate({angle}) scale({scale})"><rect x="-74" y="-104" width="148" height="208" rx="14" fill="{PAPER}" stroke="{GOLD}" stroke-width="4"/>'
            + pip(kind, 0, 0, 92, ink) + pip(kind, -50, -76, 24, ink) + pip(kind, 50, 76, 24, ink, True) + "</g>")


def die(x, y, size, angle, spots):
    at = {1: [(0, 0)], 5: [(-1, -1), (1, -1), (0, 0), (-1, 1), (1, 1)], 6: [(-1, -1), (-1, 0), (-1, 1), (1, -1), (1, 0), (1, 1)]}[spots]
    h = size / 2
    return (f'<g transform="translate({x} {y}) rotate({angle})"><rect x="{-h}" y="{-h}" width="{size}" height="{size}" rx="{size*.18}" fill="{PAPER}" stroke="{GOLD}" stroke-width="5"/>'
            + "".join(f'<circle cx="{a*size*.26}" cy="{b*size*.26}" r="{size*.085}" fill="{INK if spots != 1 else RED}"/>' for a, b in at) + "</g>")


COVERS = {
    "blackbird": ("#141d33", "BLACKBIRD"),
    "spades": ("#1b1c22", "SPADES"),
    "hearts": ("#5d111d", "HEARTS"),
    "euchre": ("#143d31", "EUCHRE"),
    "rummy": ("#5a3413", "RUMMY"),
    "shanghai": ("#123c49", "SHANGHAI"),
    "ten_thousand": ("#38214a", "TEN THOUSAND"),
}


def cover(name):
    base, title = COVERS[name]
    cx, cy = W / 2, 400
    body = f'<rect x="15" y="15" width="{W-30}" height="{H-30}" rx="28" fill="{base}"/>'
    c = f'<g transform="translate({cx} {cy})">'
    if name == "blackbird":
        body += f'<circle cx="{cx+34}" cy="{cy-60}" r="176" fill="{GOLD}"/><circle cx="{cx+92}" cy="{cy-94}" r="150" fill="{base}"/>'
        body += "".join(star(x, y, r) for x, y, r in ((130, 170, 1.8), (500, 150, 1.4), (530, 320, 2), (110, 380, 1.3), (440, 240, 1.1)))
        body += f'<path d="M46 612 C140 578 260 600 360 578 C450 558 530 566 {W-46} 540 L{W-46} 554 C530 582 460 578 366 598 C262 620 150 600 46 634 Z" fill="{GOLD}"/>'
        body += bird_art(1.12, cx - 6, 472, "#05070d", "#3f5688", "#05070d")
    elif name == "spades":
        body += c + burst(56, 196, 238, 262) + f'<circle r="184" fill="none" stroke="{GOLD}" stroke-width="5"/></g>'
        body += pip("spades", cx, cy, 262, GOLD) + pip("spades", cx, cy, 226, base) + pip("spades", cx, cy, 150, GOLD)
    elif name == "hearts":
        body += c + burst(40, 214, 236, 268) + "</g>"
        body += pip("hearts", cx, cy + 6, 380, GOLD) + pip("hearts", cx, cy + 4, 344, base) + pip("hearts", cx, cy + 2, 290, "#b3202c")
        body += f'<g transform="translate({cx} {cy}) rotate(-32)"><rect x="-252" y="-5" width="504" height="10" fill="{GOLD}"/><path d="M252 0 L214 -26 L226 0 L214 26 Z" fill="{GOLD}"/>' + "".join(f'<path d="M{-252+i*18} 0 l-22 -26 l12 0 l22 26 l-22 26 l-12 0 Z" fill="{GOLD}"/>' for i in range(4)) + "</g>"
    elif name == "euchre":
        body += c + burst(48, 236, 262, 276, 3) + "</g>"
        body += small_card(cx - 84, cy + 10, -14, "spades", INK, 1.5) + small_card(cx + 84, cy + 10, 14, "clubs", INK, 1.5)
    elif name == "rummy":
        for i, (k, ink) in enumerate((("clubs", INK), ("diamonds", RED), ("spades", INK), ("hearts", RED))):
            a = -36 + i * 24
            r = math.radians(a)
            body += small_card(cx + 290 * math.sin(r), cy + 270 - 290 * math.cos(r), a * 0.9, k, ink, 1.12)
    elif name == "shanghai":
        body += f'<circle cx="{cx}" cy="{cy-40}" r="150" fill="{GOLD}"/><circle cx="{cx}" cy="{cy-40}" r="136" fill="#a5302a"/>'
        body += f'<g transform="translate({cx} {cy-10})"><path d="M-10 -170 C70 -120 118 -40 122 60 L-10 60 Z" fill="{PAPER}"/><path d="M-26 -120 C-86 -70 -112 0 -116 60 L-26 60 Z" fill="{PAPER}"/>'
        body += "".join(f'<path d="M-10 {y} L{x} {y+8}" stroke="{GOLD}" stroke-width="5"/>' for y, x in ((-110, 58), (-50, 100), (10, 116)))
        body += f'<rect x="-22" y="-186" width="9" height="260" fill="{GOLD}"/><path d="M-150 74 L156 74 C140 128 110 142 70 142 L-70 142 C-112 142 -138 122 -150 74 Z" fill="{INK}" stroke="{GOLD}" stroke-width="5"/></g>'
        body += f'<clipPath id="sea"><rect x="44" y="520" width="{W-88}" height="200"/></clipPath><g clip-path="url(#sea)">'
        for row in range(4):
            for col in range(-1, 8):
                x = col * 96 + (48 if row % 2 else 0)
                y = 552 + row * 34
                body += f'<path d="M{x-48} {y+30} A48 48 0 0 1 {x+48} {y+30} Z" fill="{base}" stroke="{GOLD}" stroke-width="4"/><path d="M{x-28} {y+30} A28 28 0 0 1 {x+28} {y+30}" fill="none" stroke="{GOLD}" stroke-width="3"/>'
        body += "</g>"
    else:
        body += c + burst(60, 232, 262, 284, 3) + "</g>"
        body += die(cx - 92, cy + 66, 190, -12, 5) + die(cx + 100, cy + 40, 190, 16, 1) + die(cx + 2, cy - 108, 190, 6, 6)
    body += f'<rect x="60" y="668" width="{W-120}" height="140" fill="{base}"/>'
    size = 40 if len(title) > 10 else 58
    body += text(title, cx, 762, size, GOLD, 600, 28, track=0.1)
    body += f'<rect x="{cx-26}" y="796" width="52" height="3" fill="{GOLD}"/>'
    body += f'<rect x="28" y="28" width="{W-56}" height="{H-56}" rx="24" fill="none" stroke="{GOLD}" stroke-width="5"/><rect x="42" y="42" width="{W-84}" height="{H-84}" rx="14" fill="none" stroke="{GOLD}" stroke-width="1.8"/>'
    return body


def atlases():
    decks = {
        "standard": ([f"s{i:02d}" for i in range(54)], 9),
        "blackbird": ([f"b{i:02d}" for i in range(57)] + ["b56"] * 3, 10),
        "backs": ([f"back_{n}" for n in BACKS], 4),
        "covers": ([f"cover_{n}" for n in COVERS] + ["cover_spades"], 8),
    }
    for folder, (w, h) in SIZES.items():
        for deck, (names, columns) in decks.items():
            rows = len(names) // columns
            sheet = Image.new("RGBA", (w * columns, h * rows))
            for i, n in enumerate(names):
                sheet.paste(Image.open(OUT / folder / f"{n}.png"), ((i % columns) * w, (i // columns) * h))
            path = ROOT / "game" / "textures" / f"{deck}_{folder}.png"
            path.parent.mkdir(parents=True, exist_ok=True)
            sheet.save(path)
            path.with_suffix(".png.import").write_text(IMPORT.format(columns=columns, rows=rows))


IMPORT = """[remap]

importer="2d_array_texture"
type="CompressedTexture2DArray"

[params]

compress/mode=2
compress/high_quality=true
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
slices/horizontal={columns}
slices/vertical={rows}
"""


def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}"><rect width="{W}" height="{H}" fill="{PAPER}"/>{body}</svg>'


def foil_svg(body):
    out = body
    for c in set(__import__("re").findall(r"#[0-9a-f]{6}", body)):
        out = out.replace(c, "#ffffff" if c == GOLD else "#000000")
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}"><rect width="{W}" height="{H}" fill="#000000"/>{out}</svg>'


def raster(markup, size):
    big = cairosvg.svg2png(bytestring=markup.encode(), output_width=size[0] * 2, output_height=size[1] * 2)
    return Image.open(io.BytesIO(big)).convert("RGB").resize(size, Image.LANCZOS)


def save(name, body, art=None):
    for folder, size in SIZES.items():
        color = raster(svg(body), size)
        foil = raster(foil_svg(body), size).convert("L")
        if art:
            ci, fi, box = court(*art, size)
            color.paste(ci, box[:2])
            foil.paste(fi, box[:2])
            over = svg(court_frame(art[0])).replace(f'<rect width="{W}" height="{H}" fill="{PAPER}"/>', "")
            big = cairosvg.svg2png(bytestring=over.encode(), output_width=size[0], output_height=size[1])
            line = Image.open(io.BytesIO(big)).convert("RGBA")
            color.paste(line, (0, 0), line)
            mask = raster(foil_svg(court_frame(art[0])), size).convert("L")
            foil = Image.fromarray(np.maximum(np.asarray(foil), np.asarray(mask)))
        alpha = Image.fromarray(255 - (np.asarray(foil).astype(int) * 3 // 4).astype(np.uint8))
        color.putalpha(alpha)
        (OUT / folder).mkdir(parents=True, exist_ok=True)
        color.save(OUT / folder / f"{name}.png", optimize=False)


def court_frame(suit):
    ink = SUIT_INK[suit]
    return pip(suit, 166, 182, 66, ink) + pip(suit, W - 166, H - 182, 66, ink, True) + f'<rect x="116" y="122" width="{W-232}" height="{H-244}" rx="4" fill="none" stroke="{GOLD}" stroke-width="4"/>'


def main():
    only = sys.argv[1:]
    jobs = {}
    for si, suit in enumerate(("clubs", "diamonds", "hearts", "spades")):
        for rank in range(2, 11):
            jobs[f"s{si*13+rank-2:02d}"] = (number_card(suit, rank), None)
        for k, r in enumerate("JQK"):
            jobs[f"s{si*13+9+k:02d}"] = (mirrored(corner(r, suit, SUIT_INK[suit])), (suit, r))
        jobs[f"s{si*13+12:02d}"] = (ace(suit), None)
    jobs["s52"] = (joker_card(True), None)
    jobs["s53"] = (joker_card(False), None)
    for c in range(4):
        for n in range(1, 15):
            jobs[f"b{c*14+n-1:02d}"] = (bb_card(c, n), None)
    jobs["b56"] = (bird_card(), None)
    for name in BACKS:
        jobs[f"back_{name}"] = (back(name), None)
    for name in COVERS:
        jobs[f"cover_{name}"] = (cover(name), None)
    for name, (body, art) in jobs.items():
        if art and not (COURTS / f"English_pattern_{dict(J='jack', Q='queen', K='king')[art[1]]}_of_{art[0]}.svg").exists():
            print("missing court", name)
            continue
        if not only or name in only:
            save(name, body, art)

    if not only:
        atlases()


main()
