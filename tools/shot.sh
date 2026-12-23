#!/bin/bash
cd "$(dirname "$0")/../game"
size=$1; out=$2; shift 2
export DISPLAY=${DISPLAY:-:1} XAUTHORITY=${XAUTHORITY:-/run/user/$(id -u)/gdm/Xauthority}
timeout "${LIMIT:-60}" ../.tools/bin/godot --path . --audio-driver Dummy --resolution "$size" -- "out=$out" "$@" 2>&1 | grep -E 'ERROR|WARNING|error|SHADER|at:|^[A-Z]+ |trace' | head -${LINES_MAX:-25}
