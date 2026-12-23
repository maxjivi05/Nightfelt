#!/bin/bash
set -uo pipefail
size=$1
number=${SCREEN_NUMBER:-77}
shift
export XDG_RUNTIME_DIR=$(mktemp -d) WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1
chmod 700 "$XDG_RUNTIME_DIR"
unset DISPLAY WAYLAND_DISPLAY
managed=${MANAGED:-}
printf 'output HEADLESS-1 resolution %s\nxwayland %s\nfor_window [class=".*"] floating enable\n' "$size" "$([ -n "$managed" ] && echo force || echo disable)" > "$XDG_RUNTIME_DIR/sway"
sway -c "$XDG_RUNTIME_DIR/sway" > "$XDG_RUNTIME_DIR/sway.log" 2>&1 &
sway=$!
for _ in $(seq 50); do
	socket=$(find "$XDG_RUNTIME_DIR" -name 'wayland-*' ! -name '*.lock' -printf '%f\n' | head -1)
	[ -n "$socket" ] && break
	sleep 0.1
done
export WAYLAND_DISPLAY=$socket
server=
if [ -n "$managed" ]; then
	export SWAYSOCK=$(find "$XDG_RUNTIME_DIR" -name 'sway-ipc*' | head -1)
	sleep 0.5
	export DISPLAY=$(swaymsg exec 'echo $DISPLAY > '"$XDG_RUNTIME_DIR/display" > /dev/null; sleep 0.5; cat "$XDG_RUNTIME_DIR/display")
else
	Xwayland ":$number" -geometry "$size" -ac > "$XDG_RUNTIME_DIR/x.log" 2>&1 &
	server=$!
	export DISPLAY=:$number
fi
for _ in $(seq 50); do
	xdotool getdisplaygeometry > /dev/null 2>&1 && break
	sleep 0.1
done
unset WAYLAND_DISPLAY
"$@"
code=$?
kill $server "$sway" 2> /dev/null
wait 2> /dev/null
exit "$code"
