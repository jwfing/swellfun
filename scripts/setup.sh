#!/bin/bash
# Opt-in installation of a pinned macOS Wine build and Valve's Windows bootstrapper.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]] || ! /usr/bin/arch -x86_64 /usr/bin/true; then
  echo "Run from a native Apple Silicon terminal with Rosetta available." >&2
  exit 1
fi

if [[ -x MacOS/swellfun && -f Resources/setup.sh ]]; then
  cli="$PWD/MacOS/swellfun"
else
  swift build -c release --product swellfun
  cli="$(swift build -c release --show-bin-path)/swellfun"
fi
root="${SWELLFUN_HOME:-$HOME/Library/Application Support/SwellFun}"
cache="$root/downloads"
if [[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]]; then
  runtime=cx-491
  engine="$root/engines/winecx-4.9.1"
  archive="$cache/winecx-4.9.1.tar.gz"
  url="https://github.com/dappermint/winecx-gptk/releases/download/runtime-v4.9.1/Libraries.tar.gz"
  sha=edadb16265bd07547b6c470a86d3b1f6b9c7c9f7c046417e2c91dcf97bb0f3ed
  bin="Libraries/Wine/bin"
  bottle="${1:-steam-cx}"
else
  runtime=wine-11-23
  engine="$root/engines/wine-11.23"
  archive="$cache/wine-11.23.tar.xz"
  url="https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/wine-devel-11.23-macos-x64.tar.xz"
  sha=65b8b5c9a3efce2c9048e3f1210d2e16800266fd641b4ed608a74332fad23a40
  bin="Wine Devel.app/Contents/Resources/wine/bin"
  bottle="${1:-steam}"
fi
installer="$cache/SteamSetup.exe"
mkdir -p "$cache" "$root/engines"

# Never extract or execute a partial download. Keep interrupted transfers for curl -C.
verify_download() {
  local path="$1" sha="$2" url="$3"
  if [[ -f "$path" ]] && [[ "$(shasum -a 256 < "$path" | cut -d' ' -f1)" == "$sha" ]]; then
    return
  fi
  echo "Downloading $url"
  curl --fail --location --proto '=https' --retry 3 --continue-at - --output "$path.part" "$url"
  if [[ "$(shasum -a 256 < "$path.part" | cut -d' ' -f1)" != "$sha" ]]; then
    echo "Checksum mismatch for $path. Upstream may have changed. Installation stopped." >&2
    mv "$path.part" "$path.rejected"
    exit 1
  fi
  mv "$path.part" "$path"
}

if [[ ! -d "$engine" ]]; then
  verify_download "$archive" "$sha" "$url"
  stage="$(mktemp -d "$root/engines/stage.XXXXXXXX")"
  trap 'rm -rf "$stage"' EXIT
  tar -xf "$archive" -C "$stage"
  test -x "$stage/$bin/wine" && test -x "$stage/$bin/wineserver" || exit 1
  mv "$stage" "$engine"
  trap - EXIT
fi

verify_download "$installer" 7d3654531c32d941b8cae81c4137fc542172bfa9635f169cb392f245a0a12bcb \
  'https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe'
"$cli" setup --runtime "$runtime" --engine "$engine/$bin" --installer "$installer" --bottle "$bottle"
"$cli" doctor --bottle "$bottle"
if [[ $# -eq 0 ]]; then
  "$cli" steam use "$bottle"
fi
