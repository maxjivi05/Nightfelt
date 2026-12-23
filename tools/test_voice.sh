#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
opus=$(tools/fetch_opus.sh)
out=build/test_voice
mkdir -p "$out"
list() {
	sed -n "/^$2 *=/,/[^\\\\]\$/p" "$opus/$1" | grep -o '[a-z0-9_A-Z/]*\.c'
}
flags=(-g -O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer)
sources=$(list opus_sources.mk OPUS_SOURCES; list opus_sources.mk OPUS_SOURCES_FLOAT; list celt_sources.mk CELT_SOURCES; list silk_sources.mk SILK_SOURCES; list silk_sources.mk SILK_SOURCES_FLOAT)
objects=()
jobs=()
for file in $sources; do
	object=$out/${file//\//_}.o
	objects+=("$object")
	if [ ! -f "$object" ]; then
		jobs+=("$file")
	fi
done
if [ ${#jobs[@]} -gt 0 ]; then
	printf '%s\n' "${jobs[@]}" | xargs -P 8 -I{} sh -c 'f=$1; o=$2/$(echo "$f" | tr / _).o; opus=$3; shift 3; ${CC:-cc} "$@" -c "$opus/$f" -o "$o"' _ {} "$out" "$opus" "${flags[@]}" -w -DOPUS_BUILD -DOPUS_EXPORT= -DVAR_ARRAYS -DHAVE_LRINT -DHAVE_LRINTF -DENABLE_HARDENING -I"$opus/include" -I"$opus/celt" -I"$opus/silk" -I"$opus/silk/float" -I"$opus"
fi
${CXX:-c++} -std=c++17 -Wall -Wextra "${flags[@]}" -I"$opus/include" extension/tests/test_voice.cpp extension/voice_engine.cpp "${objects[@]}" -o "$out/test_voice"
"$out/test_voice"
