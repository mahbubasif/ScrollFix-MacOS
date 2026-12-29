#!/bin/zsh
# Tests the scroll logic. Needs no permissions and doesn't touch the installed app.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
swiftc Sources/Engine.swift Tests/main.swift -o "$OUT/tests"
"$OUT/tests"
