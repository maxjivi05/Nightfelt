#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools/fetch_opus.sh
tools/refresh_shaders.sh
mode=${1:-release}
team=${IOS_TEAM_ID:-TEAMID0000}
godot=${GODOT:-.tools/bin/godot}
scons=${SCONS:-scons}
bin=game/bin
library() {
	local target=$1 simulator=$2 suffix=$3 out=$4
	"$scons" platform=ios arch=arm64 target="template_$target" ios_simulator="$simulator" ios_min_version=15.0 api_version=4.7 -j"$(sysctl -n hw.ncpu)" -s
	libtool -static -o "$out" "$bin/libnightfelt.ios.template_$target.arm64$suffix.a" ".tools/godot-cpp/bin/libgodot-cpp.ios.template_$target.arm64$suffix.a"
}
mkdir -p build/ios/device build/ios/simulator
"$scons" platform=macos arch=arm64 target=template_debug api_version=4.7 -j"$(sysctl -n hw.ncpu)" -s
for target in debug release; do
	library "$target" no "" build/ios/device/libnightfelt.a
	library "$target" yes ".simulator" build/ios/simulator/libnightfelt.a
	frame="$bin/libnightfelt.ios.template_$target.xcframework"
	if [ -d "$frame" ]; then
		rm -r "$PWD/$bin/libnightfelt.ios.template_$target.xcframework"
	fi
	xcodebuild -create-xcframework -library build/ios/device/libnightfelt.a -library build/ios/simulator/libnightfelt.a -output "$frame"
done
sed -i '' "s/TEAMID0000/$team/" game/export_presets.cfg
"$godot" --headless --path game --import
"$godot" --headless --path game --export-"$mode" iOS "$PWD/build/ios/Nightfelt.xcodeproj"
sed -i '' "s/$team/TEAMID0000/" game/export_presets.cfg
configuration=$([ "$mode" = release ] && echo Release || echo Debug)
if [ "$team" = TEAMID0000 ]; then
	xcodebuild -project build/ios/Nightfelt.xcodeproj -scheme Nightfelt -configuration "$configuration" -sdk iphoneos -derivedDataPath build/ios/derived CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
	mkdir -p build/ios/Payload
	cp -R "build/ios/derived/Build/Products/$configuration-iphoneos/Nightfelt.app" build/ios/Payload/
	(cd build/ios && zip -qry ../nightfelt-unsigned.ipa Payload)
else
	xcodebuild -project build/ios/Nightfelt.xcodeproj -scheme Nightfelt -configuration "$configuration" -sdk iphoneos -archivePath build/ios/Nightfelt.xcarchive -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" archive
	xcodebuild -exportArchive -archivePath build/ios/Nightfelt.xcarchive -exportOptionsPlist tools/ios_export.plist -exportPath build/ios/signed -allowProvisioningUpdates
	cp build/ios/signed/*.ipa build/nightfelt.ipa
fi
