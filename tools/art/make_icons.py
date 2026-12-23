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
    "people": f'<circle cx="38" cy="34" r="15" {LINE}/><path d="M12 80 C12 62 24 56 38 56 C52 56 64 62 64 80 M62 20 C72 21 77 27 77 35 C77 42 73 47 66 49 M74 58 C84 61 89 68 89 80" {LINE}/>',
    "chat": f'<path d="M24 20 H76 C82 20 86 24 86 30 V58 C86 64 82 68 76 68 H50 L32 84 V68 H24 C18 68 14 64 14 58 V30 C14 24 18 20 24 20 Z M34 38 H66 M34 51 H54" {LINE}/>',
    "smile": f'<circle cx="50" cy="50" r="36" {LINE}/><path d="M34 58 C38 68 62 68 66 58" {LINE}/><circle cx="38" cy="42" r="5.5" fill="#fff"/><circle cx="62" cy="42" r="5.5" fill="#fff"/>',
    "mic": f'<rect x="37" y="12" width="26" height="46" rx="13" {LINE}/><path d="M22 46 C22 62 34 72 50 72 C66 72 78 62 78 46 M50 72 V88 M36 88 H64" {LINE}/>',
    "mic_off": f'<path d="M37 40 V25 C37 17 43 12 50 12 C57 12 63 17 63 25 V46 M37 46 C38 53 43 58 50 58 M22 46 C22 62 34 72 50 72 C56 72 62 70 67 67 M78 46 C78 51 77 55 75 58 M50 72 V88 M36 88 H64 M16 16 L86 86" {LINE}/>',
    "share": f'<path d="M50 62 V16 M34 31 L50 15 L66 31 M34 44 H24 V84 H76 V44 H66" {LINE}/>',
    "crown": '<path fill="#fff" d="M14 74 L8 30 L32 48 L50 18 L68 48 L92 30 L86 74 Z M16 80 H84 V88 H16 Z"/>',
}
INK = 'fill="none" stroke="#2a1a08" stroke-width="6.5" stroke-linecap="round" stroke-linejoin="round"'
DOT = 'fill="#2a1a08"'


def face(features, top="#f6cf7c", low="#c98a2e"):
    return f'<defs><radialGradient id="g" cx=".38" cy=".3" r=".85"><stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{low}"/></radialGradient></defs><circle cx="50" cy="50" r="42" fill="url(#g)" stroke="#8a5a18" stroke-width="2.5"/>{features}'


EYES = f'<ellipse cx="36" cy="42" rx="5" ry="7" {DOT}/><ellipse cx="64" cy="42" rx="5" ry="7" {DOT}/>'
REACTIONS = {
    "smile": face(EYES + f'<path d="M30 58 C36 74 64 74 70 58" {INK}/>'),
    "laugh": face(f'<path d="M27 44 C30 35 40 35 43 44 M57 44 C60 35 70 35 73 44" {INK}/><path d="M27 55 H73 C72 74 62 81 50 81 C38 81 28 74 27 55 Z" fill="#5a1a26"/><path d="M37 73 C42 65 58 65 63 73 C59 79 55 81 50 81 C45 81 41 79 37 73 Z" fill="#e8737a"/><path d="M29 55 H71 L70 62 H30 Z" fill="#fff"/>'),
    "wink": face(f'<ellipse cx="36" cy="42" rx="5" ry="7" {DOT}/><path d="M56 43 C60 37 68 37 72 43 M32 60 C40 72 60 72 69 56" {INK}/>'),
    "cool": face(f'<path d="M16 34 H84 V42 C84 52 76 56 69 56 C60 56 55 50 53 42 H47 C45 50 40 56 31 56 C24 56 16 52 16 42 Z" fill="#16203a"/><path d="M24 39 L33 50 M60 39 L69 50" stroke="#6f86b8" stroke-width="4" stroke-linecap="round"/><path d="M36 68 C44 75 56 75 66 65" {INK}/>'),
    "shock": face(f'<circle cx="35" cy="42" r="9" fill="#fff"/><circle cx="65" cy="42" r="9" fill="#fff"/><circle cx="35" cy="42" r="4.5" {DOT}/><circle cx="65" cy="42" r="4.5" {DOT}/><path d="M26 27 C30 23 36 22 40 24 M60 24 C64 22 70 23 74 27" {INK}/><ellipse cx="50" cy="69" rx="9" ry="12" fill="#5a1a26"/>'),
    "sad": face(EYES + f'<path d="M32 72 C38 60 62 60 68 72 M27 32 L38 27 M73 32 L62 27" {INK}/><path d="M69 51 C75 60 76 63 73 67 C70 70 65 69 64 65 C63 61 66 57 69 51 Z" fill="#6f9ee8"/>'),
    "angry": face(f'<ellipse cx="36" cy="47" rx="5" ry="6" {DOT}/><ellipse cx="64" cy="47" rx="5" ry="6" {DOT}/><path d="M24 32 L42 40 M76 32 L58 40 M34 72 C40 62 60 62 66 72" {INK}/>', "#f0948c", "#b83a40"),
    "sleepy": face(f'<path d="M27 45 C31 51 39 51 43 45 M57 45 C61 51 69 51 73 45" {INK}/><ellipse cx="50" cy="68" rx="7" ry="6" fill="#5a1a26"/><path d="M66 10 H84 L67 28 H86" fill="none" stroke="#f4ecda" stroke-width="6" stroke-linejoin="round" stroke-linecap="round"/>', "#b9c4e6", "#6a7ab0"),
    "heart": '<defs><radialGradient id="g" cx=".35" cy=".25" r=".9"><stop offset="0" stop-color="#ff8f94"/><stop offset="1" stop-color="#b8242f"/></radialGradient></defs><path d="M50 88 C20 66 8 50 8 33 C8 19 18 11 29 11 C38 11 46 16 50 25 C54 16 62 11 71 11 C82 11 92 19 92 33 C92 50 80 66 50 88 Z" fill="url(#g)"/>',
    "thumb": '<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#f6cf7c"/><stop offset="1" stop-color="#c98a2e"/></linearGradient></defs><path d="M36 46 L52 12 C60 10 66 16 65 24 L62 40 H82 C89 40 93 46 91 52 L83 80 C81 86 77 89 71 89 H36 Z" fill="url(#g)" stroke="#8a5a18" stroke-width="2.5" stroke-linejoin="round"/><rect x="9" y="44" width="21" height="46" rx="5" fill="#33508c"/>',
    "flame": '<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#f0503c"/><stop offset="1" stop-color="#f6a63c"/></linearGradient></defs><path d="M52 6 C56 24 80 36 80 62 C80 82 66 94 50 94 C34 94 20 82 20 63 C20 50 28 42 32 32 C36 38 39 41 40 47 C48 38 53 24 52 6 Z" fill="url(#g)"/><path d="M52 48 C54 58 65 64 65 76 C65 86 58 92 50 92 C42 92 35 86 35 77 C35 70 40 66 42 60 C45 63 46 65 46 68 C50 62 52 56 52 48 Z" fill="#ffe08a"/>',
    "crown": '<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#f9dc92"/><stop offset="1" stop-color="#c98a2e"/></linearGradient></defs><path d="M14 74 L8 30 L32 48 L50 16 L68 48 L92 30 L86 74 Z M15 79 H85 V89 H15 Z" fill="url(#g)" stroke="#8a5a18" stroke-width="2" stroke-linejoin="round"/><circle cx="50" cy="64" r="6" fill="#b8242f"/><circle cx="29" cy="66" r="4.5" fill="#33508c"/><circle cx="71" cy="66" r="4.5" fill="#33508c"/>',
}
for name, body in REACTIONS.items():
    cairosvg.svg2png(bytestring=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{body}</svg>'.encode(), write_to=str(OUT / f"react_{name}.png"), output_width=192, output_height=192)
for name, body in ICONS.items():
    cairosvg.svg2png(bytestring=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{body}</svg>'.encode(), write_to=str(OUT / f"{name}.png"), output_width=128, output_height=128)
for name, d in scope["PIPS"].items():
    cairosvg.svg2png(bytestring=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="-58 -58 116 116"><path d="{d}" fill="#fff" fill-rule="evenodd"/></svg>'.encode(), write_to=str(OUT / f"{name}.png"), output_width=128, output_height=128)
