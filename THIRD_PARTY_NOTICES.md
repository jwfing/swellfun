# Third-party components

SwellFun is original Swift orchestration code, licensed GPL-3.0-only.
No code from Whisky or CrossOver and no third-party executable, DLL, or runtime
is included in this source archive.

Users may register a runtime they obtained independently, for example:

- Wine: https://www.winehq.org/ (LGPL; check exact source/version)
- Wine macOS builds: https://github.com/Gcenx/macOS_Wine_builds
- Community Whisky: https://github.com/frankea/Whisky (GPL-3.0)
- Community WineCX build: https://github.com/dappermint/winecx-gptk
- DXMT: https://github.com/3Shain/dxmt (LGPL-2.1-or-later)
- DXVK: https://github.com/doitsujin/dxvk (Zlib)
- MoltenVK: https://github.com/KhronosGroup/MoltenVK (Apache-2.0)

Steam is Valve proprietary software. Rosetta and Metal are Apple system
components. Apple GPTK/D3DMetal is neither included nor managed by this MVP.
Respect each independent component's license. Before distributing any
third-party runtime, audit its exact build, source availability and notices.

The optional installer in scripts/setup.sh fetches WineCX 4.9.1 (including DXVK and DXMT) from
https://github.com/dappermint/winecx-gptk/releases/tag/runtime-v4.9.1 on macOS 26+
or Wine Devel 11.23 from
https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.23 and Valve's
Windows bootstrapper from https://store.steampowered.com/about/ at run time.
Both files are downloaded directly to the user's data directory. The local
SwellFun.app build contains the installer script and no third-party binaries.
