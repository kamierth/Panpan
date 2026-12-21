#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
build="${RELAY_BUILD_DIR:-$HOME/relaychat-build}"
prefix="${CMAKE_PREFIX_PATH:-$HOME/coderound-i1/prefix;$HOME/coderound-i1/libs/usr}"
cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$prefix"
cmake --build "$build" --parallel 4
export RELAY_DB="${RELAY_DB:-$HOME/relaychat.sqlite3}"
exec "$build/relaychat"
