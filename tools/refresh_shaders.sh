#!/bin/bash
cd "$(dirname "$0")/../game"
for shader in trace_compute trace_hardware; do
	for cached in .godot/imported/$shader.glsl-*.res; do
		if [ -f "$cached" ] && [ shaders/trace_body.glslinc -nt "$cached" ]; then
			rm -f "$cached" "${cached%.res}.md5"
		fi
	done
done
exit 0
