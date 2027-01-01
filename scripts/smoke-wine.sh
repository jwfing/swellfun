#!/bin/bash
# Explicit, offline smoke test on an already provisioned bottle.
set -euo pipefail
cd "$(dirname "$0")/.."
cli=".build/release/swellfun"
id="${1:-$("$cli" steam current)}"
root="${SWELLFUN_HOME:-$HOME/Library/Application Support/SwellFun}"
"$cli" doctor --bottle "$id"
windows="$root/bottles/$id/prefix/drive_c/windows"
for dir in system32 syswow64; do
  exe="$windows/$dir/cmd.exe"
  file "$exe"
  "$cli" run "$id" "$exe" -- /c ver
  "$cli" logs --bottle "$id" --tail 6 | grep -i 'Microsoft Windows'
done
"$cli" steam games --bottle "$id"
