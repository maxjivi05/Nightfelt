# Nightfelt

Seven classic table games on one 3D table, for Android, iOS, Linux and Windows, in portrait and landscape.

Blackbird, Spades, Hearts, Euchre, Rummy, Shanghai and Ten Thousand, against opponents that plan with Monte Carlo search, remember every card played and learn how each player bids and plays.

## Layout

| Path | Contents |
|---|---|
| `core/` | Rules, search and tests in C++17 with no engine dependency |
| `extension/` | Godot binding for the core |
| `game/` | Godot 4.8 project: table, cards, shaders, ray tracing, interface |
| `tools/` | Art generation, screenshots, Android, iOS and desktop builds |
| `docs/` | Architecture, rules with sources, legal notes |

## Building

Android needs the SDK, NDK 30, godot-cpp in `.tools/godot-cpp`, Godot 4.8 in `.tools/bin/godot` and a Python environment with SCons in `.tools/venv`.

```
tools/build_android.sh debug
tools/build_android.sh emulator
```

Linux and Windows builds both come from a Linux machine. Windows needs MinGW-w64 (`x86_64-w64-mingw32-g++`). The archives land in `build/`.

```
tools/build_desktop.sh linux
tools/build_desktop.sh windows
```

iOS needs a Mac with Xcode 26. Without `IOS_TEAM_ID` the result is an unsigned `.ipa`. The `iOS` workflow does the same on a hosted runner.

```
tools/build_ios.sh release
```

The first build downloads the Opus source into `.tools` and checks its SHA-256. Voice tests:

```
tools/test_voice.sh
.tools/bin/godot --headless --path game --script res://dev/voice_check.gd
```

## Playing on a computer

| Keys | Action |
|---|---|
| Left, Right | Choose a card or a die |
| Space | Pick it up or put it back |
| Enter | Confirm |
| Up, Down | Reach the buttons and return to the hand |
| Right click | Put back every raised card |
| H, S, C, R, M | Hint, sort, chat, reactions, microphone |
| Esc | Back or menu |
| F11, Alt+Enter | Full screen |

A controller works the same way through its directional pad.

`tools/offscreen.sh 1920x1080 tools/desktop_play.sh build/run "run:build/linux/nightfelt.x86_64" wait:8 key:Return shot:` drives a finished build on a hidden display and saves pictures. It needs sway, Xwayland, xdotool, xwd and ffmpeg; run Windows builds through `wine`.

## Ray tracing

Off, compute, or hardware where the GPU supports ray queries. Rays give soft lamp shadows, ambient occlusion and reflections. Tracing stops once the table is still and the image has settled.

## Credits and license

- Court figures: English pattern playing cards by Dmitry Fomin, Wikimedia Commons, CC0
- Materials: `smoked_walnut_veneer`, `velour_velvet`, `leather_red_03` and the `cowboy_town_saloon` environment, Poly Haven, CC0
- Fonts: Bodoni Moda and Hanken Grotesk, SIL Open Font License 1.1, texts in `game/fonts`
- Godot Engine and godot-cpp, MIT
- Opus 1.6.1 voice codec, Xiph.Org Foundation and contributors, BSD 3-clause, text in `game/fonts/Opus-BSD.txt`
- Firebase Cloud Messaging client for Android, Google, Apache License 2.0
- Rounded box ray intersection based on work by Inigo Quilez, MIT
- Rules researched from the sources listed in `docs/rules.md`

Sounds, icons, number cards, card backs and covers were made for this project.
