#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools/setup.sh android
tools/refresh_shaders.sh
mode=${1:-debug}
arch=arm64
preset=Android
out=nightfelt-$mode
if [ "$mode" = emulator ]; then
	mode=debug
	arch=x86_64
	preset=Emulator
	out=nightfelt-emulator
fi
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Android/Sdk}
.tools/venv/bin/scons platform=android arch=$arch target=template_$mode api_version=4.7 ndk_version=30.0.16248370 -j"$(nproc)" -s
mkdir -p build
export XDG_CONFIG_HOME=$PWD/.tools/config
export XDG_DATA_HOME=$PWD/.tools/share
version=4.8.stable
templates=$XDG_DATA_HOME/godot/export_templates/$version
template=game/android/build
if [ "$(cat game/android/.build_version 2>/dev/null)" != "$version" ]; then
	mkdir -p "$template"
	unzip -qo "$templates/android_source.zip" -d "$template"
	touch "$template/.gdignore"
	echo "$version" > game/android/.build_version
fi
export GRADLE_OPTS="-Dorg.gradle.daemon=false ${GRADLE_OPTS:-}"
bash "$template/gradlew" -p push --project-cache-dir "$PWD/build/push-cache" --no-daemon -q install
export GODOT_ANDROID_KEYSTORE_DEBUG_PATH=$PWD/.tools/debug.keystore GODOT_ANDROID_KEYSTORE_DEBUG_USER=androiddebugkey GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD=android
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH=$GODOT_ANDROID_KEYSTORE_DEBUG_PATH GODOT_ANDROID_KEYSTORE_RELEASE_USER=androiddebugkey GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=android
.tools/bin/godot --headless --path game --export-"$mode" "$preset" "$PWD/build/$out.apk"
