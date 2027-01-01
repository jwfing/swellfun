#!/bin/bash
# Integration test with mock executables. No Wine, Steam, network or live game required.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v swift >/dev/null; then
  echo "Swift toolchain not installed" >&2
  exit 1
fi
swift build
cli="$(swift build --show-bin-path)/swellfun"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export SWELLFUN_HOME="$tmp/data"
mkdir -p "$tmp/runtime/bin"
cat > "$tmp/runtime/bin/wine" <<'MOCK'
#!/bin/sh
set -eu
case "${1:-}" in
  --version) echo wine-mock-1;;
  wineboot)
    mkdir -p "$WINEPREFIX/drive_c/windows/system32" "$WINEPREFIX/drive_c/windows/syswow64"
    touch "$WINEPREFIX/system.reg"
    ;;
  notepad) echo "mock-notepad";;
  *SteamSetup.exe)
    dir="$WINEPREFIX/drive_c/Program Files (x86)/Steam"
    mkdir -p "$dir/steamapps"
    touch "$dir/steam.exe"
    printf '"AppState" { "appid" "620" "name" "Mock Game" }\n' > "$dir/steamapps/appmanifest_620.acf"
    ;;
  *steam.exe)
    if [ "${2:-}" = "-applaunch" ]; then
      echo "mock-play-${3:-}"
    else
      echo "mock-steam"
    fi
    ;;
  *) echo "unexpected mock argument" >&2; exit 99;;
esac
MOCK
cat > "$tmp/runtime/bin/wineserver" <<'MOCK'
#!/bin/sh
set -eu
test -n "$WINEPREFIX"
echo "mock-wineserver $*"
MOCK
chmod +x "$tmp/runtime/bin/wine" "$tmp/runtime/bin/wineserver"

# Minimal PE header fixture — not an actual executable.
{
  printf 'MZ'
  dd if=/dev/zero bs=1 count=58 2>/dev/null
  printf '\100\000\000\000PE\000\000\114\001'
} > "$tmp/SteamSetup.exe"

"$cli" --version | grep -q '0.1.0'
"$cli" runtime import mock "$tmp/runtime"
"$cli" runtime list | grep -q 'wine-mock-1'
"$cli" bottle create steam --runtime mock
"$cli" bottle list | grep -q 'steam'
"$cli" run steam notepad
"$cli" steam install --bottle steam --installer "$tmp/SteamSetup.exe"
"$cli" steam open --bottle steam
"$cli" steam games --bottle steam | grep -q '620.*Mock Game'
"$cli" steam play 620 --bottle steam
"$cli" bottle stop steam
"$cli" logs --bottle steam --tail 100 | grep -q 'mock-play-620'
if "$cli" bottle create steam --runtime mock; then
  echo "Duplicate bottle unexpectedly succeeded" >&2; exit 1
fi
if "$cli" bottle create ../escape --runtime mock; then
  echo "Invalid bottle ID unexpectedly succeeded" >&2; exit 1
fi
if "$cli" steam play 0 --bottle steam; then
  echo "Invalid App ID unexpectedly succeeded" >&2; exit 1
fi
echo "Mock integration test passed."
