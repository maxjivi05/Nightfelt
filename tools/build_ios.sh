#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
godot=${GODOT:-.tools/bin/godot}
team=${IOS_TEAM_ID:-TEAMID0000}
if [ "$(uname)" = Darwin ]; then
	scons=${SCONS:-scons}
	jobs=$(sysctl -n hw.ncpu)
else
	scons=${SCONS:-$PWD/.tools/venv/bin/scons}
	jobs=$(nproc)
	export XDG_DATA_HOME=$PWD/.tools/share
fi

placeholder() {
	local frame=game/bin/libnightfelt.ios.template_$1.xcframework
	mkdir -p "$frame/ios-arm64"
	cp tools/ios/placeholder.plist "$frame/Info.plist"
	printf '!<arch>\n' > "$frame/ios-arm64/libnightfelt.a"
}

import() {
	placeholder debug
	placeholder release
	GODOT=$godot tools/import.sh mobile
}

project() {
	local kind=$1 mode=$2
	if [ -d "$root/build/ios/$kind" ]; then
		mv "$root/build/ios/$kind" "$(mktemp -d)/"
	fi
	mkdir -p "build/ios/$kind"
	cp game/export_presets.cfg build/ios/presets.cfg
	trap 'cp "$root/build/ios/presets.cfg" "$root/game/export_presets.cfg"' EXIT
	python3 tools/ios/presets.py game/export_presets.cfg "$kind" "$team"
	"$godot" --headless --path game --export-"$mode" iOS "$root/build/ios/$kind/Nightfelt.xcodeproj"
	cp build/ios/presets.cfg game/export_presets.cfg
	trap - EXIT
	python3 tools/ios/info.py "build/ios/$kind/Nightfelt/Nightfelt-Info.plist"
	test -s "build/ios/$kind/Nightfelt.pck"
}

library() {
	local kind=$1 target=$2 simulator=$3 suffix=$4
	local frame=build/ios/$kind/Nightfelt/dylibs/bin/libnightfelt.ios.template_$target.xcframework
	local out=build/ios/library/$kind
	mkdir -p "$out"
	"$scons" platform=ios arch=arm64 target="template_$target" ios_simulator="$simulator" ios_min_version=15.0 api_version=4.7 -j"$jobs" -s
	libtool -static -no_warning_for_no_symbols -o "$out/libnightfelt.a" "game/bin/libnightfelt.ios.template_$target.arm64$suffix.a" ".tools/godot-cpp/bin/libgodot-cpp.ios.template_$target.arm64$suffix.a"
	if [ -d "$root/$frame" ]; then
		mv "$root/$frame" "$(mktemp -d)/"
	fi
	xcodebuild -create-xcframework -library "$out/libnightfelt.a" -output "$frame"
}

retag() {
	local frame=build/ios/simulator/Nightfelt.xcframework
	mkdir -p build/ios/engine
	python3 tools/ios/simulator_library.py "$frame/ios-arm64/libgodot.a" build/ios/engine/libgodot.a $(basename -a $rebuilt)
	: > "$frame/ios-arm64/libgodot.a"
}

engine() {
	local work=build/ios/engine
	local built
	built=$work/libmetal-$(cat tools/ios/metal_simulator.patch tools/ios/missing_symbols.c | cksum | cut -d ' ' -f 1).a
	if [ ! -f "$built" ]; then
		if [ ! -d .tools/godot-source/.git ]; then
			git clone -q --depth 1 -b 4.8-stable https://github.com/godotengine/godot .tools/godot-source
			git -C .tools/godot-source apply "$root/tools/ios/metal_simulator.patch"
		fi
		mkdir -p "$work"
		local objects=()
		for part in $rebuilt; do
			objects+=("bin/obj/$part.ios.template_debug.arm64.simulator.o")
		done
		(cd .tools/godot-source && "$scons" platform=ios arch=arm64 target=template_debug production=yes ios_simulator=yes accesskit=no vulkan=no -j"$jobs" "${objects[@]}")
		xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -c tools/ios/missing_symbols.c -o "$work/missing_symbols.o"
		libtool -static -o "$built" "$work/missing_symbols.o" "${objects[@]/#/.tools/godot-source/}"
	fi
	libtool -static -no_warning_for_no_symbols -o build/ios/simulator/Nightfelt.xcframework/ios-arm64_x86_64-simulator/libgodot.a "$work/libgodot.a" "$built"
}

simulator() {
	engine
	library simulator debug yes .simulator
	xcodebuild -project build/ios/simulator/Nightfelt.xcodeproj -scheme Nightfelt -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios/simulator/derived CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO DEBUG_INFORMATION_FORMAT=dwarf -quiet build
}

package() {
	local configuration
	configuration=$([ "$1" = release ] && echo Release || echo Debug)
	library device "$1" no ""
	if [ "$team" = TEAMID0000 ]; then
		xcodebuild -project build/ios/device/Nightfelt.xcodeproj -scheme Nightfelt -configuration "$configuration" -sdk iphoneos -derivedDataPath build/ios/device/derived CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -quiet build
		mkdir -p build/ios/device/Payload
		cp -R "build/ios/device/derived/Build/Products/$configuration-iphoneos/Nightfelt.app" build/ios/device/Payload/
		(cd build/ios/device && zip -qry ../../nightfelt-unsigned.ipa Payload)
	else
		xcodebuild -project build/ios/device/Nightfelt.xcodeproj -scheme Nightfelt -configuration "$configuration" -sdk iphoneos -archivePath build/ios/device/Nightfelt.xcarchive -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" archive
		xcodebuild -exportArchive -archivePath build/ios/device/Nightfelt.xcarchive -exportOptionsPlist tools/ios/export.plist -exportPath build/ios/device/signed -allowProvisioningUpdates
		cp build/ios/device/signed/*.ipa build/nightfelt.ipa
	fi
}

host() {
	local platform=linux arch=x86_64
	if [ "$(uname)" = Darwin ]; then
		platform=macos
		arch=arm64
	fi
	"$scons" platform=$platform arch=$arch target=template_debug api_version=4.7 -j"$jobs" -s
}

rebuilt="drivers/metal/metal_device_properties
drivers/metal/pixel_formats
drivers/metal/rendering_context_driver_metal
drivers/metal/rendering_device_driver_metal
servers/rendering/renderer_rd/forward_mobile/render_forward_mobile"
tools/fetch_opus.sh > /dev/null
step=${1:-release}
case $step in
host) host;;
projects)
	import
	project device "${2:-release}"
	project simulator debug
	retag
	;;
package) package "${2:-release}";;
simulator) simulator;;
release | debug)
	host
	import
	project device "$step"
	package "$step"
	;;
*)
	echo "usage: tools/build_ios.sh [release|debug|host|projects|package|simulator]" >&2
	exit 2
	;;
esac
