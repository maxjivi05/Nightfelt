#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
godot=${GODOT:-.tools/bin/godot}
logs=build/checks
games=(blackbird spades hearts euchre rummy shanghai ten_thousand)
mkdir -p "$logs"
run() {
	local mode=$1 game=$2
	timeout "${LIMIT:-150}" "$godot" --headless --path game -- out=none server=http://127.0.0.1:9 "$mode=$game" hands="${HANDS:-1}" > "$logs/$mode-$game.log" 2>&1
}
export -f run
export godot logs
for mode in soak resume; do printf "$mode %s\n" "${games[@]}"; done | xargs -P "${JOBS:-$(nproc)}" -L 1 bash -c 'run "$0" "$1"'
failed=0
for game in "${games[@]}"; do
	soak=$logs/soak-$game.log
	resume=$logs/resume-$game.log
	grep -q "^SOAK $game hands=[1-9][0-9]* mismatches=0$" "$soak" && ! grep -q "SCRIPT ERROR" "$soak" && first=ok || first=FAILED
	good=$(grep -c "^RESUME $game .*same=true usable=true" "$resume")
	all=$(grep -c "^RESUME $game " "$resume")
	[ "$good" -ge 3 ] && [ "$good" = "$all" ] && ! grep -q "SCRIPT ERROR" "$resume" && second=ok || second=FAILED
	printf '%-14s play %-7s resume %s (%s of %s)\n' "$game" "$first" "$second" "$good" "$all"
	if [ "$first$second" != okok ]; then
		failed=1
		grep -hE "SCRIPT ERROR|same=false|usable=false|mismatches=[1-9]" "$soak" "$resume" | head -5
	fi
done
exit $failed
