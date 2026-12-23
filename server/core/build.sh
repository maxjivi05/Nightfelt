#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
em=${EMXX:-.tools/emsdk/upstream/emscripten/em++}
"$em" -std=c++17 -O3 -flto -fno-exceptions -fno-rtti -sSTANDALONE_WASM -sINITIAL_MEMORY=16MB -sALLOW_MEMORY_GROWTH=1 -sSTACK_SIZE=1MB --no-entry core/src/*.cpp server/core/bridge.cpp -o server/src/core.wasm
ls -la server/src/core.wasm
