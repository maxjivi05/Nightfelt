#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/test_core
mkdir -p "$out"
flags=(-std=c++17 -O2 -g -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover=undefined -Icore/src)
export out
printf '%s\n' core/src/*.cpp core/tests/test_*.cpp | xargs -P "$(nproc)" -I{} sh -c 'f=$1; shift; ${CXX:-c++} "$@" -c "$f" -o "$out/$(basename "$f" .cpp).o"' _ {} "${flags[@]}"
core=()
for file in core/src/*.cpp; do
	core+=("$out/$(basename "$file" .cpp).o")
done
tests=()
for file in core/tests/test_*.cpp; do
	name=$(basename "$file" .cpp)
	tests+=("$name")
	${CXX:-c++} "${flags[@]}" "$out/$name.o" "${core[@]}" -o "$out/$name"
done
printf '%s\n' "${tests[@]}" | xargs -P "$(nproc)" -I{} sh -c 'if "$out/{}" > "$out/{}.log" 2>&1; then echo "{} ok"; else echo "{} FAILED"; tail -30 "$out/{}.log"; exit 1; fi'
