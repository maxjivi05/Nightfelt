#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
purpose=${1:?usage: tools/import.sh desktop|mobile|checks}
godot=${GODOT:-.tools/bin/godot}
swap() {
	local from=$1 to=$2
	shift 2
	for file in "$@"; do
		sed "s|$from|$to|" "$file" > "$file.new"
		mv "$file.new" "$file"
	done
}
if [ -n "${CI:-}" ]; then
	case $purpose in
	desktop) swap import_etc2_astc=true import_etc2_astc=false game/project.godot ;;
	mobile) swap import_s3tc_bptc=true import_s3tc_bptc=false game/project.godot ;;
	checks)
		swap import_etc2_astc=true import_etc2_astc=false game/project.godot
		swap compress/high_quality=true compress/high_quality=false game/textures/*.import
		;;
	*) echo "unknown purpose $purpose" >&2; exit 2 ;;
	esac
fi
tools/refresh_shaders.sh
"$godot" --headless --path game --import
