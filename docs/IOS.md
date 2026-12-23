# iOS builds

## Steps

`tools/build_ios.sh` has separate steps, so the slow asset import can run on Linux and the Mac only compiles.

| Step | Where | Result |
|---|---|---|
| `host` | Linux or Mac | Library for the editor |
| `projects release` | Linux or Mac | `build/ios/device` and `build/ios/simulator`, two Xcode projects |
| `package release` | Mac | `build/nightfelt-unsigned.ipa`, or a signed `build/nightfelt.ipa` when `IOS_TEAM_ID` is set |
| `simulator` | Mac | Debug app for the iOS Simulator |
| `release` or `debug` | Mac | `host`, `projects` and `package` for devices |

Only the simulator project contains `game/dev`. `tools/ios/presets.py` changes the preset for that export and the script restores it afterwards.

## Workflow

`.github/workflows/ios.yml` runs by hand or from another workflow. The input `simulator` runs the app on an iPhone and an iPad, and `native` runs the same screens on macOS. The app is the artifact `nightfelt-ios`. Pictures and logs are in `nightfelt-ios-proof`.

```
gh workflow run ios.yml --ref BRANCH -f simulator=true
```

On a private repository each Mac minute counts ten times.

## Simulator

`tools/run_ios_simulator.sh "iPhone 17 Pro" build/proof/iphone` installs the app, starts `game/dev/phone.gd` and takes a picture of every screen in both orientations. It also opens the keyboard, traces rays, changes the audio session, sends the app to the background and brings it back. It fails on a crash, a script or shader error, an error in the log, or a blank picture.

Godot supports only the Compatibility renderer in the simulator, and the simulator library in its official templates has no arm64 code. This project draws with Metal, so the script does two things:

1. `tools/ios/simulator_library.py` marks the official device library as simulator code.
2. Five engine files are compiled again with `tools/ios/metal_simulator.patch`. It reports the GPU family the renderer asks for, aligns uniform buffers to 256 bytes, avoids heaps, memoryless textures and timed presentation, replaces the unused default cube map arrays with cube maps, and lowers the lightmap limit so shaders stay within 31 textures. The game uses no lightmaps.

Release builds use the untouched official library.

| Check | Shows | Does not show |
|---|---|---|
| Simulator | The exported app starts, its shaders compile for Metal, layout, safe areas, rotation, keyboard, suspend and resume | Speed, memory, heat, argument buffers, haptics, a real microphone or speaker, signing |
| Native Metal on macOS | The unpatched Metal driver with argument buffers | Anything about iOS itself |

## Before the App Store

- An Apple Developer account, a team ID and a bundle ID are needed to sign.
- The privacy answers in App Store Connect must match the manifest: user ID, contacts (the friends list) and other user content (reported chat), all linked to the user, for app functionality, with no tracking.
- Invite notifications work on Android only.
