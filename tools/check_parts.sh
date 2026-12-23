#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
godot=${GODOT:-.tools/bin/godot}
logs=build/checks
mkdir -p "$logs"
parts=(sound voice online)
pids=()
for part in "${parts[@]}"; do
	timeout "${LIMIT:-240}" "$godot" --headless --path game --script "res://dev/${part}_check.gd" > "$logs/$part.log" 2>&1 &
	pids+=($!)
done
failed=0
for i in "${!parts[@]}"; do
	if wait "${pids[$i]}" && ! grep -q "SCRIPT ERROR" "$logs/${parts[$i]}.log"; then
		echo "${parts[$i]} ok"
	else
		echo "${parts[$i]} FAILED"
		grep -E "FAIL|SCRIPT ERROR" "$logs/${parts[$i]}.log" | head -10
		failed=1
	fi
done
exit $failed
