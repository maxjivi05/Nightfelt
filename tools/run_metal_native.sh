#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
godot=${GODOT:-.tools/bin/godot}
out=$PWD/$1
size=${2:-640x643}
mkdir -p "$out"
"$godot" --path game --resolution "$size" --rendering-method mobile --rendering-driver metal --log-file "$out/log.txt" ++ out=x phone "shots=$out" server=http://127.0.0.1:9 > /dev/null 2>&1 &
pid=$!
for _ in $(seq "${LIMIT:-240}"); do
	kill -0 $pid 2> /dev/null || break
	sleep 1
done
kill $pid 2> /dev/null && echo "stopped after the time limit"
grep '^PHONE' "$out/log.txt"
if grep -nE 'SCRIPT ERROR|SHADER ERROR|Parse Error|^ERROR' "$out/log.txt"; then
	exit 1
fi
grep -q '^PHONE DONE faults=0' "$out/log.txt"
