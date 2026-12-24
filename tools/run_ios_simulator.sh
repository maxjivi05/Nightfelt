#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."
name=$1
out=$2
app=build/ios/simulator/derived/Build/Products/Debug-iphonesimulator/Nightfelt.app
bundle=com.maxjivi05.nightfelt
limit=${LIMIT:-720}
mkdir -p "$out"
device=$(xcrun simctl list devices available -j | python3 tools/ios/pick_device.py "$name") || exit 1
echo "$name is $device"
faults=0
fault() {
	echo "FAULT $name: $1"
	faults=$((faults + 1))
}
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b > /dev/null
xcrun simctl install "$device" "$app" || exit 1
xcrun simctl privacy "$device" grant microphone "$bundle"
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
documents=$data/Documents
log=$out/log.txt
mkdir -p "$documents"
: > "$out/stderr.txt"
xcrun simctl launch --stdout="$PWD/$out/stdout.txt" --stderr="$PWD/$out/stderr.txt" "$device" "$bundle" --log-file "$documents/phone.log" ++ out=x phone hold server=http://127.0.0.1:9 | tee "$out/launch.txt"
pid=$(sed -n 's/.*: \([0-9][0-9]*\)$/\1/p' "$out/launch.txt")
[ -n "$pid" ] || fault "did not start"
sleep 1.5
xcrun simctl io "$device" screenshot "$out/launch.png" > /dev/null 2>&1
end=$((SECONDS + limit))
taken=" "
suspended=
while [ -n "$pid" ]; do
	if [ -f "$documents/phone.log" ]; then
		cp "$documents/phone.log" "$log"
	else
		: > "$log"
	fi
	for tag in $(sed -n 's/^PHONE READY //p' "$log"); do
		case $taken in *" $tag "*) continue ;; esac
		xcrun simctl io "$device" screenshot "$out/$tag.png" > /dev/null 2>&1 || fault "no picture of $tag"
		taken="$taken$tag "
		: > "$documents/go_$tag"
	done
	if [ -z "$suspended" ] && grep -q '^PHONE SUSPEND' "$log"; then
		suspended=1
		xcrun simctl launch "$device" com.apple.Preferences
		sleep 4
		xcrun simctl launch "$device" "$bundle" | grep -q ": $pid$" || fault "came back as a new process"
	fi
	grep -q '^PHONE DONE' "$log" && break
	if ! kill -0 "$pid" 2> /dev/null; then
		sleep 1
		cp "$documents/phone.log" "$log" 2> /dev/null
		grep -q '^PHONE DONE' "$log" || fault "stopped early"
		break
	fi
	if [ $SECONDS -gt $end ]; then
		fault "took longer than $limit seconds"
		xcrun simctl io "$device" screenshot "$out/stuck.png" > /dev/null 2>&1
		sample "$pid" 2 -file "$out/sample.txt" > /dev/null 2>&1
		break
	fi
	sleep 0.5
done
grep '^PHONE' "$log"
grep -q '^PHONE DONE faults=0' "$log" || fault "the check did not finish cleanly"
grep -nE 'SCRIPT ERROR|SHADER ERROR|Parse Error|^ERROR|USER ERROR' "$log" | grep -vF 'Parameter "wd" is null.' | head -40 | grep . && fault "errors in the log"
if [ $faults -gt 0 ]; then
	tail -40 "$log"
	tail -c 3000 "$out/stderr.txt"
	xcrun simctl spawn "$device" log show --last 8m --style compact --predicate 'process == "Nightfelt" AND messageType >= 16' > "$out/system.txt" 2>&1
	find "$HOME/Library/Logs/DiagnosticReports" -name 'Nightfelt*' -exec cp {} "$out/" \;
fi
python3 tools/ios/look.py "$out"/*.png || fault "blank picture"
xcrun simctl shutdown "$device"
echo "$name finished with $faults faults"
[ $faults -eq 0 ]
