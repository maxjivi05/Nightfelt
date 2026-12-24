#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=4.8-stable
folder=4.8.stable
cpp=7d69bf214ce5f4bd2a75ce9047f606bdd536e679
editor=Godot_v${version}_linux.x86_64
editor_sum=3b56f9fe8f0ea24c9af9ed820d6f7897664aef4aa0fba5fa8cfc2ed6022782bba1a7a1ca69b940e680b0e942b3e154c651db1609c9eb9c96f31f2fad8352193b
bundle=Godot_v${version}_export_templates.tpz
bundle_sum=1a9f118018565249d83751c9278940b08c1c00bf5c02951a55741a122cefed497fe7178832ec3818b3887f7adab03b0e4f07b0526080325292d2a08679f7e307
source=https://github.com/godotengine/godot-builds/releases/download/$version
templates=.tools/share/godot/export_templates/$folder
download() {
	local file=$1 sum=$2
	if [ ! -f ".tools/dl/$file" ]; then
		mkdir -p .tools/dl
		curl -fsSL --retry 4 -o ".tools/dl/$file.part" "$source/$file"
		mv ".tools/dl/$file.part" ".tools/dl/$file"
	fi
	echo "$sum  .tools/dl/$file" | sha512sum -c --quiet
}
wanted=(version.txt icudt_godot.dat)
for platform in "$@"; do
	case $platform in
	linux) wanted+=(linux_debug.x86_64 linux_release.x86_64) ;;
	windows) wanted+=(windows_debug_x86_64.exe windows_release_x86_64.exe) ;;
	android) wanted+=(android_debug.apk android_release.apk android_source.zip) ;;
	ios) wanted+=(ios.zip) ;;
	*) echo "unknown platform $platform" >&2; exit 2 ;;
	esac
done
if [ ! -x .tools/bin/godot ]; then
	download "$editor.zip" "$editor_sum"
	mkdir -p .tools/bin
	unzip -qo ".tools/dl/$editor.zip" -d .tools/bin
	ln -sf "$editor" .tools/bin/godot
fi
missing=()
for file in "${wanted[@]}"; do
	[ -f "$templates/$file" ] || missing+=("templates/$file")
done
if [ $# -gt 0 ] && [ ${#missing[@]} -gt 0 ]; then
	download "$bundle" "$bundle_sum"
	mkdir -p "$templates"
	unzip -qjo ".tools/dl/$bundle" "${missing[@]}" -d "$templates"
fi
if [ ! -d .tools/godot-cpp/.git ]; then
	git init -q .tools/godot-cpp
	git -C .tools/godot-cpp remote add origin https://github.com/godotengine/godot-cpp
	git -C .tools/godot-cpp fetch -q --depth 1 origin "$cpp"
	git -C .tools/godot-cpp checkout -q FETCH_HEAD
fi
if [ ! -x .tools/venv/bin/scons ]; then
	python3 -m venv .tools/venv
	.tools/venv/bin/pip install -q scons==4.11.1
fi
tools/fetch_opus.sh > /dev/null
if [[ " $* " == *" android "* ]]; then
	settings=.tools/config/godot/editor_settings-4.8.tres
	if [ ! -f .tools/debug.keystore ]; then
		keytool -genkeypair -keystore .tools/debug.keystore -storepass android -keypass android -alias androiddebugkey -dname "CN=Android Debug,O=Android,C=US" -keyalg RSA -keysize 2048 -validity 10000
	fi
	if ! ls .tools/config/godot/editor_settings-4*.tres > /dev/null 2>&1; then
		mkdir -p .tools/config/godot
		cat > "$settings" <<-SETTINGS
		[gd_resource type="EditorSettings" format=3]

		[resource]
		export/android/java_sdk_path = "${JAVA_HOME:?set JAVA_HOME to a JDK}"
		export/android/android_sdk_path = "${ANDROID_HOME:-$HOME/Android/Sdk}"
		export/android/debug_keystore = "$PWD/.tools/debug.keystore"
		export/android/debug_keystore_pass = "android"
		SETTINGS
	fi
fi
