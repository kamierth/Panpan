#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build="${RELAY_BUILD_DIR:-$HOME/relaychat-build}"
prefix="${CMAKE_PREFIX_PATH:-$HOME/coderound-i1/prefix;$HOME/coderound-i1/libs/usr}"
cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$prefix"
cmake --build "$build" --parallel 4
exec "$build/relaychat"
