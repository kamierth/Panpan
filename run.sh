#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
build="${RELAY_BUILD_DIR:-$HOME/panpan-build}"
export PANPAN_SECURITY="${PANPAN_SECURITY:-$HOME/.config/panpan}"
# Optional per-install proxy for WSL networks without direct HTTPS access.
if [[ -z "${https_proxy:-}${HTTPS_PROXY:-}" && -s "$PANPAN_SECURITY/https_proxy" ]]; then
    export https_proxy="$(<"$PANPAN_SECURITY/https_proxy")"
fi
export RELAY_DB="${RELAY_DB:-$HOME/.local/share/panpan/chat.db}"
export RELAY_KEYS="${RELAY_KEYS:-$HOME/.local/share/panpan/api.db}"
for file in "$PANPAN_SECURITY"/{ready,chat.key,api.key,server.crt,server.key} "$RELAY_DB" "$RELAY_KEYS"; do
    [[ -f "$file" ]] || { echo "Missing $file. See secure_setup.py in README." >&2; exit 1; }
done
prefix="${CMAKE_PREFIX_PATH:-$HOME/panpan-deps/prefix;$HOME/panpan-deps/usr;$HOME/coderound-i1/libs/usr}"
export CPLUS_INCLUDE_PATH="$HOME/panpan-deps/usr/include/x86_64-linux-gnu${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$prefix"
cmake --build "$build" --parallel 4
exec "$build/relaychat"
