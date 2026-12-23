#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
platform=${1:?usage: tools/build_desktop.sh linux|windows}
godot=${GODOT:-.tools/bin/godot}
scons=${SCONS:-.tools/venv/bin/scons}
case $platform in
linux) preset=Linux binary=nightfelt.x86_64 extra=() ;;
windows) preset=Windows binary=Nightfelt.exe extra=(use_mingw=yes) ;;
*) echo "unknown platform $platform" >&2; exit 2 ;;
esac
tools/setup.sh "$platform"
export XDG_DATA_HOME=$PWD/.tools/share
tools/refresh_shaders.sh
"$scons" platform="$platform" arch=x86_64 target=template_release api_version=4.7 -j"$(nproc)" -s "${extra[@]}"
out=build/$platform
mkdir -p "$out"
"$godot" --headless --path game --import
"$godot" --headless --path game --export-release "$preset" "$PWD/$out/$binary"
for file in "$binary" "${binary%.*}.pck"; do
	[ -s "$out/$file" ] || { echo "missing $out/$file" >&2; exit 1; }
done
cp game/icon.png "$out/nightfelt.png"
if [ "$platform" = linux ]; then
	strip "$out"/libnightfelt.*.so
	cp tools/nightfelt.desktop "$out/"
	tar -C build --transform 's,^linux,Nightfelt,' -czf build/nightfelt-linux.tar.gz linux
else
	rm "$PWD/build/windows/nightfelt.png"
	python3 - <<'PY'
import pathlib
import zipfile
with zipfile.ZipFile("build/nightfelt-windows.zip", "w", zipfile.ZIP_DEFLATED) as z:
    for f in sorted(pathlib.Path("build/windows").iterdir()):
        z.write(f, "Nightfelt/" + f.name)
PY
fi
ls -la build/nightfelt-"$platform".*
