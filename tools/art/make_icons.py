from pathlib import Path

import cairosvg

src = Path(__file__).with_name("make_cards.py").read_text()
scope = {"__file__": str(Path(__file__).with_name("make_cards.py")), "__name__": "art"}
exec(src.replace("\n\nmain()\n", "\n"), scope)
OUT = Path(__file__).resolve().parents[2] / "game" / "icons"
OUT.mkdir(parents=True, exist_ok=True)

LINE = 'fill="none" stroke="#fff" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"'
ICONS = {
    "menu": f'<path d="M20 32 H80 M20 50 H80 M20 68 H80" {LINE}/>',
    "back": f'<path d="M60 22 L32 50 L60 78" {LINE}/>',
    "close": f'<path d="M26 26 L74 74 M74 26 L26 74" {LINE}/>',
    "gear": '<path fill="#fff" fill-rule="evenodd" d="M43 10 H57 L60 23 L69 27 L80 19 L90 29 L82 40 L86 49 L98 52 V60 L84 63 L80 72 L87 83 L77 92 L66 84 L58 88 L55 98 H45 L42 88 L33 84 L22 92 L12 82 L20 71 L16 62 L4 58 V48 L17 46 L20 37 L13 26 L23 17 L34 24 L41 21 Z M50 38 A16 16 0 1 0 50.1 38 Z" transform="translate(4 -2) scale(.92)"/>',
    "hint": f'<path d="M50 14 C32 14 22 27 22 41 C22 54 32 58 35 68 H65 C68 58 78 54 78 41 C78 27 68 14 50 14 Z M38 80 H62 M43 90 H57" {LINE}/>',
    "book": f'<path d="M50 26 C40 18 26 18 16 21 V76 C26 73 40 73 50 81 C60 73 74 73 84 76 V21 C74 18 60 18 50 26 Z M50 26 V80" {LINE}/>',
    "chart": f'<path d="M20 80 V52 M40 80 V30 M60 80 V44 M80 80 V18" {LINE}/>',
    "sort": f'<path d="M30 20 V80 M30 80 L16 64 M30 80 L44 64 M70 80 V20 M70 20 L56 36 M70 20 L84 36" {LINE}/>',
    "swap": f'<path d="M20 36 H78 M64 22 L78 36 L64 50 M80 66 H22 M36 52 L22 66 L36 80" {LINE}/>',
    "crown": '<path fill="#fff" d="M14 74 L8 30 L32 48 L50 18 L68 48 L92 30 L86 74 Z M16 80 H84 V88 H16 Z"/>',
}
for name, body in ICONS.items():
    cairosvg.svg2png(bytestring=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{body}</svg>'.encode(), write_to=str(OUT / f"{name}.png"), output_width=128, output_height=128)
for name, d in scope["PIPS"].items():
    cairosvg.svg2png(bytestring=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="-58 -58 116 116"><path d="{d}" fill="#fff" fill-rule="evenodd"/></svg>'.encode(), write_to=str(OUT / f"{name}.png"), output_width=128, output_height=128)
