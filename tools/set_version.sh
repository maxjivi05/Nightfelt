#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:?usage: tools/set_version.sh 1.2.3 code}
code=${2:?usage: tools/set_version.sh 1.2.3 code}
[[ $name =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $code =~ ^[0-9]+$ ]] || { echo "expected a version such as 1.2.3 and a number" >&2; exit 2; }
presets=game/export_presets.cfg
sed -i -E "s|^version/code=.*|version/code=$code|; s|^version/name=.*|version/name=\"$name\"|; s|^application/short_version=.*|application/short_version=\"$name\"|; s|^application/version=.*|application/version=\"$code\"|; s|^application/(file\|product)_version=.*|application/\1_version=\"$name.0\"|" "$presets"
sed -i -E "s|^config/version=.*|config/version=\"$name\"|" game/project.godot
grep -nE "version" "$presets" game/project.godot
