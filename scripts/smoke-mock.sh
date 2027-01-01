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
    # Real wineboot can exit before wineserver writes the registry.
    ;;
  notepad) echo "mock-notepad";;
  *SteamSetup.exe)
    dir="$WINEPREFIX/drive_c/Program Files (x86)/Steam"
    mkdir -p "$dir/steamapps"
    echo "installer-${2:-interactive}"
    cp "$1" "$dir/steam.exe"
    printf '"AppState" { "appid" "620" "name" "Mock Game" }\n' > "$dir/steamapps/appmanifest_620.acf"
    ;;
  *[Ss]team.exe)
    if [ "${2:-}" = "-mock-update" ]; then
      mkdir -p logs
      echo "Update complete, launching Steam..." >> logs/bootstrap_log.txt
      exit 42
    fi
    if [ "${2:-}" = "-mock-error" ]; then exit 42; fi
    if [ "${2:-}" = "-applaunch" ]; then
      echo "mock-play-${3:-}"
      printf 'arg=<%s>\n' "$@"
    else
      echo "mock-steam-${2:-}"
    fi
    ;;
  *) echo "unexpected mock argument" >&2; exit 99;;
esac
MOCK
cat > "$tmp/runtime/bin/wineserver" <<'MOCK'
#!/bin/sh
set -eu
test -n "$WINEPREFIX"
if [ "$1" = "-w" ]; then touch "$WINEPREFIX/system.reg"; fi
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
export SWELLFUN_HOME="$tmp/fresh setup"
"$cli" setup --engine "$tmp/runtime" --installer "$tmp/SteamSetup.exe"
"$cli" setup --engine "$tmp/runtime"
"$cli" doctor --bottle steam | grep -q wine-mock-1
test "$("$cli" steam current)" = steam
"$cli" setup --engine "$tmp/runtime" --installer "$tmp/SteamSetup.exe" --bottle second
"$cli" steam use second
test "$("$cli" steam current)" = second
if "$cli" steam use missing; then exit 1; fi
"$cli" steam open
grep -q 'mock-steam-' "$SWELLFUN_HOME/logs/second.log"
"$cli" steam use steam
"$cli" steam open -- -silent
"$cli" steam open -- -mock-update
if "$cli" steam open -- -mock-error; then
  echo "Stale update log masked a failure" >&2; exit 1
fi
"$cli" steam play 620 -- -windowed 'two words; $HOME'
log="$SWELLFUN_HOME/logs/steam.log"
test "$(grep -c 'installer-/S' "$log")" = 1
grep -q 'mock-steam--silent' "$log"
grep -Fq 'arg=<two words; $HOME>' "$log"
if "$cli" setup --runtime different --engine "$tmp/runtime"; then
  echo "Incompatible setup unexpectedly succeeded" >&2; exit 1
fi
mv "$SWELLFUN_HOME/bottles/steam/prefix/system.reg" "$tmp/backup.reg"
if "$cli" steam open; then
  echo "Launched a damaged bottle" >&2; exit 1
fi
echo "Mock integration test passed."
