# SwellFun

An open-source, CLI-first Windows Steam game runner for Apple Silicon macOS.
**Version 0.1.0 — technical MVP; real Wine/Steam compatibility is not yet verified.**

SwellFun is a thin, original Swift orchestration layer over an existing Wine
runtime. It does not emulate Windows itself, distribute Wine, patch Steam,
bypass DRM or anti-cheat, or contain Apple's proprietary graphics components.

## Quick start (Apple Silicon Mac)

Requirements: macOS 15+, Xcode or Command Line Tools with Swift 5.9+, and a
trusted, self-contained Wine build with x86 + x64 Windows support. If the Wine
host executable is x86_64, Rosetta must be available on your macOS version.
Install Rosetta using the system prompt or Apple's documented
`softwareupdate --install-rosetta` command; SwellFun never installs it silently.

Extract/copy the contents of this source directory into your existing Git
repository. From its root:

```sh
swift --version
swift test
bash scripts/smoke-mock.sh
swift build -c release
CLI="$(swift build -c release --show-bin-path)/swellfun"
"$CLI" doctor
```

### 1. Register an engine

For a simple baseline, install Wine Stable via Homebrew if its cask is
available for your OS, or obtain a trusted release from
[Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).

```sh
brew install --cask wine-stable
```

Find the Wine binary directory (actual bundle layout may differ):

```sh
find /Applications -maxdepth 7 -type f -name wine 2>/dev/null
```

Pass an existing bundle/root or the **exact directory containing both
`wine` and `wineserver`**. Example path only:

```sh
"$CLI" runtime import stable "/Applications/Wine Stable.app"
"$CLI" doctor --runtime stable
"$CLI" runtime list
```

If Wine Stable cannot run Steam, that is not unexpected. Try a compatible
WineCX-based runtime instead, preferably a pinned and reviewed release from
[community Whisky](https://github.com/frankea/Whisky) or
[winecx-gptk](https://github.com/dappermint/winecx-gptk).
Extract the full runtime into a stable, user-owned path, keep its relative
library layout intact, then import the directory containing its Wine tools.
For example:

```sh
"$CLI" runtime import cx "$HOME/Engines/winecx/Libraries/Wine/bin"
"$CLI" doctor --runtime cx
```

Registration executes `wine --version` and stores absolute paths. It does not
download, copy, sign, patch, or sandbox the engine. Only register trusted
executables. Runtimes which need extra launcher-specific setup may need an
adapter and are not guaranteed to work. Keep registered builds in immutable,
versioned directories rather than upgrading them in place.

### 2. Test the base Wine path

```sh
"$CLI" bottle create baseline --runtime stable
"$CLI" run baseline notepad
```

Close Notepad to return to Terminal. A successful Notepad run establishes a
basic window only, not game compatibility. If initialization fails, the partial
prefix is retained for debugging, and its name cannot be reused automatically.

### 3. Install Steam

Download the **Windows** Steam installer from Valve's official page:
https://store.steampowered.com/about/ (choose the Windows download).
The macOS Steam DMG will not work. Use the default installation path.

```sh
"$CLI" steam install --bottle baseline --installer "$HOME/Downloads/SteamSetup.exe"
"$CLI" steam open --bottle baseline
```

Finish the installer using its UI. If the installer automatically launches
Steam and Terminal is still busy, complete login or exit Steam first.
Sign in with your existing Steam account in the official Steam UI. No
credentials are collected by SwellFun.

Download a Windows game using Steam's library. Use a second Terminal when
Steam is running, with the same CLI path and SWELLFUN_HOME if customized:

```sh
"$CLI" steam games --bottle baseline
"$CLI" steam play 620 --bottle baseline  # Example App ID only; choose an owned game
"$CLI" logs --bottle baseline --tail 100
```

Game listing reads the main Steam library's appmanifest files only; a
manifest may describe a partially downloaded game. External Steam libraries
and owned-but-not-installed games are not enumerated yet. Launch is delegated
to Steam, including its ownership and installation checks. An exit code from
Wine does not prove a game successfully rendered or remained running.

### 4. Try a graphics backend (experimental)

WineD3D is the baseline and needs no extra files. For DXMT/DXVK, register a
**matching macOS-compatible engine + graphics DLL package**. The engine must
already contain its required native libraries/bridges (e.g. DXMT winemetal,
or DXVK Wine Vulkan + compatible loader/ICD). Do not mix an arbitrary Linux
DXVK release with macOS Wine. SwellFun only stages PE DLLs into a fresh
prefix and sets process-local DLL overrides; it does not install native
graphics libraries or validate the driver feature set.

Expected DLL layout (both x64 and x32/x86 required):

```text
DXMT/
  x64/d3d10core.dll, d3d11.dll, dxgi.dll
  x32/d3d10core.dll, d3d11.dll, dxgi.dll
DXVK/
  x64/d3d9.dll, d3d10core.dll, d3d11.dll, dxgi.dll
  x32/d3d9.dll, d3d10core.dll, d3d11.dll, dxgi.dll
```

Example, after substituting actual directories:

```sh
"$CLI" runtime import cx-dxmt "$HOME/Engines/winecx/Libraries/Wine/bin" \
  --dxmt "$HOME/Engines/winecx/Libraries/DXMT"
"$CLI" bottle create steam-dxmt --runtime cx-dxmt --backend dxmt
"$CLI" steam install --bottle steam-dxmt --installer "$HOME/Downloads/SteamSetup.exe"
"$CLI" steam open --bottle steam-dxmt
```

For DXVK, register another runtime ID with `--dxvk DIR` and create with
`--backend dxvk`. Backend is immutable for each bottle in this MVP: use a
fresh bottle to test another backend. No existing user prefix is edited, and
DLL directory entries are removed before replacement so the shared runtime
is not overwritten through a symlink. Architecture checks are not proof of
DLL ABI compatibility. DX12, D3DMetal/GPTK and KosmicKrisp configuration are
deferred pending real runtime and licensing verification.

## Commands

Run `swellfun --help` for the full CLI reference.

| Command | Purpose |
| --- | --- |
| doctor [--runtime ID] | Host and runtime diagnostics |
| runtime import ID PATH | Register local engine, optional graphics DLL paths |
| runtime list | List registered engines |
| bottle create ID --runtime ID | Initialize isolated WoW64 prefix |
| bottle list | List initialized bottles |
| bottle stop ID | Stop the selected prefix's wineserver (unsaved progress may be lost) |
| run BOTTLE EXE [-- ARG ...] | Run a Windows program or Wine built-in |
| steam install --bottle ID --installer PATH | Start official Windows installer |
| steam open --bottle ID | Launch Windows Steam |
| steam games --bottle ID | List local app manifests |
| steam play APPID --bottle ID | Request a Steam game launch |
| logs --bottle ID [--tail N] | Read the prefix's recent logs |

All Wine commands invoke the selected Wine binaries directly rather than via
shell evaluation. The CLI waits for the launched Wine process; a child process
may outlive it. Use a separate Terminal to inspect logs. Prefer exiting Steam
and games normally; only use `bottle stop` if needed.

## Storage

```text
~/Library/Application Support/SwellFun/
  runtimes/<id>.json
  bottles/<id>/bottle.json
  bottles/<id>/prefix/
  logs/<id>.log
```

Override via `SWELLFUN_HOME` (useful for clean tests). Data is not written into
`~/.wine`. By default Wine debugging is quiet. For troubleshooting:

```sh
SWELLFUN_WINEDEBUG=+timestamp,+seh "$CLI" steam open --bottle baseline
"$CLI" logs --bottle baseline --tail 200
```

Logs are local, can grow large, and may contain local paths or sensitive game
diagnostics. Review and redact before sharing. Back up game saves and account
data before deleting a prefix manually. A Bottle is not a security sandbox:
Windows applications may access files available to your macOS user.

## Development

```sh
swift test
bash scripts/smoke-mock.sh
swift build -c release
```

`SwellFunCore` owns storage, runtime selection, process environment, graphics
staging and Steam manifest parsing. `SwellFunCLI` contains only command
dispatch and orchestration. There are no external Swift package dependencies.

The XCTest suite tests IDs, metadata, process environment, mock process
execution, PE architecture checks, DLL staging and Steam manifest parsing.
The integration script tests the CLI against a shell-based fake Wine runtime.
Neither proves Windows or graphics compatibility.

This archive was created in a Linux environment without Swift or Xcode.
The Swift build, XCTest suite and mock integration script have not been
executed there. The macOS CI workflow is provided for compilation and tests
when you push your repository. Actual Steam login, downloads and gameplay
must be tested on a real Apple Silicon Mac.

## First real-Mac test checklist

- [ ] `swift test` and mock smoke script both pass.
- [ ] `doctor` reports ARM64 and selected Wine version.
- [ ] Fresh WoW64 prefix initializes and Notepad opens.
- [ ] Windows Steam installer completes.
- [ ] Steam UI renders and accepts normal account login.
- [ ] A game you own downloads and starts.
- [ ] Play for 10 minutes: graphics, audio, input and save behavior.
- [ ] Compare baseline, DXMT and DXVK in separate bottles if applicable.

## Planned next

1. Confirm real Mac run and fix issues on the actual chosen runtime.
2. Add checksummed, versioned runtime manifests and a downloader.
3. Add declarative game profiles, dependency recipes and diagnostics export.
4. Add a reviewed GPTK importer if licensing and integration allow it; research
   KosmicKrisp and future CPU translation independently of UI.
5. Add a SwiftUI application on top of the core module.

SwellFun is GPL-3.0-only; see LICENSE and THIRD_PARTY_NOTICES.md. No third-party
binary or upstream Whisky code is bundled in this archive.
