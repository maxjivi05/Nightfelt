#!/bin/bash
set -euo pipefail
version=1.6.1
sum=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
tools=$(cd "$(dirname "$0")/.." && pwd)/.tools
opus=$tools/opus-$version
if [ ! -f "$opus/include/opus.h" ]; then
	mkdir -p "$tools"
	work=$(mktemp -d "$tools/opus-XXXXXX")
	curl -fsSL --retry 4 -o "$work/opus.tar.gz" "https://downloads.xiph.org/releases/opus/opus-$version.tar.gz"
	if command -v sha256sum > /dev/null; then
		found=$(sha256sum "$work/opus.tar.gz" | cut -d ' ' -f 1)
	else
		found=$(shasum -a 256 "$work/opus.tar.gz" | cut -d ' ' -f 1)
	fi
	if [ "$found" != "$sum" ]; then
		echo "opus-$version.tar.gz has the wrong SHA-256: $found" >&2
		exit 1
	fi
	tar -xzf "$work/opus.tar.gz" -C "$work"
	mv "$work/opus-$version" "$opus"
	rm "$work/opus.tar.gz"
	rmdir "$work"
fi
echo "$opus"
