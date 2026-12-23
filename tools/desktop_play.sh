#!/bin/bash
set -uo pipefail
folder=$1
shift
mkdir -p "$folder"
log=$folder/log.txt
: > "$log"
pid=
number=0
trap '[ -n "$pid" ] && kill "$pid" 2> /dev/null' EXIT
for step in "$@"; do
	what=${step%%:*}
	value=${step#*:}
	case $what in
	run)
		$value >> "$log" 2>&1 &
		pid=$!
		;;
	wait) sleep "$value" ;;
	key) xdotool key --delay 60 $value ;;
	move) xdotool mousemove ${value/,/ } ;;
	click) xdotool mousemove ${value/,/ } sleep 0.1 click 1 ;;
	stop)
		kill "$pid"
		wait "$pid" 2> /dev/null
		;;
	size)
		window=$(xdotool search --onlyvisible --name Nightfelt | tail -1)
		xdotool windowsize "$window" ${value/x/ } windowmove "$window" 0 0
		;;
	shot)
		xwd $([ -n "${MANAGED:-}" ] && echo "-id $(xdotool search --onlyvisible --name Nightfelt | tail -1)" || echo -root) -silent | ffmpeg -v error -y -f xwd_pipe -i - "$folder/$number.png"
		number=$((number + 1))
		;;
	esac
done
