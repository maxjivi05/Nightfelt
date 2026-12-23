#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-debug}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Android/Sdk}
.tools/venv/bin/scons platform=android arch=arm64 target=template_$mode api_version=4.7 ndk_version=30.0.16248370 -j12 -s
mkdir -p build
export XDG_CONFIG_HOME=$PWD/.tools/config
export GODOT_ANDROID_KEYSTORE_DEBUG_PATH=$PWD/.tools/debug.keystore GODOT_ANDROID_KEYSTORE_DEBUG_USER=androiddebugkey GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD=android
.tools/bin/godot --headless --path game --export-"$mode" Android "$PWD/build/nightfelt-$mode.apk"
