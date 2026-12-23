# Nightfelt

Seven classic table games on one 3D table, for Android, iOS, Linux and Windows, in portrait and landscape.

Blackbird, Spades, Hearts, Euchre, Rummy, Shanghai and Ten Thousand, against opponents that plan with Monte Carlo search, remember every card played and learn how each player bids and plays.

![Home](docs/images/home.jpg)

| Spades | Rummy |
|---|---|
| ![Spades](docs/images/spades.jpg) | ![Rummy](docs/images/rummy.jpg) |

| Hearts | Blackbird |
|---|---|
| ![Hearts](docs/images/hearts.jpg) | ![Blackbird](docs/images/blackbird.jpg) |

## Layout

| Path | Contents |
|---|---|
| `core/` | Rules, search and tests in C++17 with no engine dependency |
| `extension/` | Godot binding for the core |
| `game/` | Godot 4.8 project: table, cards, shaders, ray tracing, interface |
| `tools/` | Art generation, screenshots, Android, iOS and desktop builds |
| `docs/` | Architecture, rules with sources, legal notes |

## Building

Every script sets up what it needs on first use: Godot 4.8 and its export templates, godot-cpp, SCons and the Opus source are downloaded into `.tools` at pinned versions and checked against their hashes.

| Target | Command | Also needed |
|---|---|---|
| Android | `tools/build_android.sh release` | Linux, a JDK in `JAVA_HOME`, the Android SDK with NDK 30.0.16248370 |
| Android emulator | `tools/build_android.sh emulator` | the same |
| Linux | `tools/build_desktop.sh linux` | Linux |
| Windows | `tools/build_desktop.sh windows` | Linux with MinGW-w64 |
| iOS | `tools/build_ios.sh release` | a Mac with Xcode 26 |

Results land in `build/`. Without `IOS_TEAM_ID` the iOS result is an unsigned `.ipa`.

To work on the project, run `tools/setup.sh`, build the library with `.tools/venv/bin/scons platform=linux target=template_debug api_version=4.7` and open `game/` in `.tools/bin/godot`.

## Checks

| Command | What it covers |
|---|---|
| `tools/test_core.sh` | Rules, search and the network format, with sanitizers |
| `tools/test_voice.sh` | Voice codec, echo guard and hostile packets |
| `tools/check_game.sh` | Plays and resumes all seven games without a window |
| `tools/check_parts.sh` | Sound files and playback, voice chat, and saving when storage is full |
| `cd server && npm test` | Online play against a local server |

The `Checks` workflow runs all of them on every pull request.

## Releasing

1. Run `tools/set_version.sh 1.2.3 45` on a branch, where 45 is one more than the last Android version code, and merge it.
2. Push the tag `v1.2.3`. The `Release` workflow builds every platform and leaves a draft release to review and publish.

Optional repository secrets for Android builds:

| Secret | Purpose |
|---|---|
| `ANDROID_KEYSTORE` | Base64 of the signing key. Without it each build gets a new key and cannot update an installed copy. |
| `GOOGLE_SERVICES` | Contents of `google-services.json`, which turns on invite notifications |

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

## Sound

Every sound is synthesized by `tools/art/make_sounds.py`, which needs numpy and an `ffmpeg` with libvorbis. The result is the same on every run. `tools/art/sound_report.py sheet.png` prints loudness, peak, crest factor, spectral centroid and decay for each sound and draws waveforms and spectrograms.

```
.tools/venv/bin/python tools/art/make_sounds.py
.tools/bin/godot --headless --path game --import
.tools/bin/godot --headless --path game --script res://dev/sound_check.gd
```

`game/autoload/sound.gd` maps events to buses and priorities. `Sound.play(event, strength, position)` places a sound from the camera's view of the table.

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
