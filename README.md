# SwellFun 0.1.0

SwellFun 是一个在 Apple Silicon Mac 上运行 Windows 版 Steam 和游戏的中文启动器。它负责准备 Wine 环境、配置图形库和启动游戏。登录、授权、下载、更新和云存档由 Steam 处理。

在 macOS 27.2.1、Rosetta 和 WineCX 4.9.1 上，已验证 Steam 登录和游戏下载。《Kena: Bridge of Spirits》2.08 使用 DX11 和 DXMT 后，实测主菜单、3D 背景和声音正常。尚未系统测试长时间游玩、存档读写、手柄或其他游戏。

[《Kena》DXMT 与 D3DMetal 性能基准](docs/benchmarks/kena-2027-01-01/README.md)记录了 720p 主菜单的帧率、帧间隔和整机 GPU 占用率，附分段采样数据。D3DMetal 只在临时环境中测试。

## 下载与首次使用

准备一台运行 macOS 15 或更高版本的 Apple Silicon Mac，并安装 [Rosetta](https://support.apple.com/zh-cn/102527)。推荐使用 macOS 26 或 27。首次安装需要联网，请为引擎、Steam 和游戏预留空间。

1. 下载 [SwellFun-0.1.0-arm64.zip](https://github.com/jwfing/swellfun/releases/download/v0.1.0/SwellFun-0.1.0-arm64.zip)，解压后将 **SwellFun.app** 拖到「应用程序」并打开。预编译版无需安装 Xcode。此版本使用本地签名，未经 Apple 公证，macOS 可能阻止首次打开。
2. 点击 **下载并安装**。安装脚本会下载并校验 Wine 引擎和 [Valve 的 Windows 安装程序](https://store.steampowered.com/about/)，再创建独立的 Windows 环境。
3. 点击 **打开 Steam**。首次更新可能分几轮，期间 Steam 会自动重启。等登录页出现后，在 Steam 窗口中登录并下载游戏。
4. 下载完成后回到 SwellFun，点击 **刷新**，再点击游戏旁的 **启动**。也可输入 Steam App ID，点击 **按 ID 启动**。首次运行《Kena》请从 SwellFun 启动，以便应用游戏专用配置。

如果选择从源码构建，请先安装带有 Swift 5.9 或更高版本的 Xcode 或命令行工具，然后双击仓库根目录的 **SwellFun.command**。它会编译、签名并打开 `.build/SwellFun.app`。之后从第 2 步继续。

安装脚本根据系统版本选择引擎。每个环境（Bottle）都有独立的虚拟 C 盘、注册表、登录状态和本地游戏库。

| macOS | 默认引擎 | 环境名 | 已知情况 |
| --- | --- | --- | --- |
| 26 及以上 | [WineCX 4.9.1](https://github.com/dappermint/winecx-gptk/releases/tag/runtime-v4.9.1) | `steam-cx` | 已在本机验证 Steam 和《Kena》 |
| 15 | [Wine Devel 11.23](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.23) | `steam` | Steam 登录窗口可能黑屏，未验证《Kena》 |

## 游戏和存档在哪里

默认数据目录是 `~/Library/Application Support/SwellFun/`。游戏保存在该目录中的 Windows 环境里，与源码、`.build` 和原生 Mac 版 Steam 游戏库分开。重新构建 App 会保留已下载的游戏。

在 Finder 按 **⌘⇧G**，粘贴以下路径即可打开默认 `steam-cx` 游戏库。其他环境请将 `steam-cx` 换成实际名称。

```text
~/Library/Application Support/SwellFun/bottles/steam-cx/prefix/drive_c/Program Files (x86)/Steam/steamapps/
```

| 位置 | 内容 |
| --- | --- |
| `steamapps/common/` | 已安装游戏，例如 `Kena Bridge of Spirits/` |
| `steamapps/downloading/` | Steam 下载或更新时暂存的游戏文件 |
| `steamapps/appmanifest_*.acf` | SwellFun 读取的本地游戏清单，可能包含未下载完的项目 |
| `drive_c/users/<用户名>/AppData/Local/Kena/Saved/SaveGames/` | 《Kena》在虚拟 C 盘中的本地存档 |

SwellFun 根目录下的 `downloads/` 用于缓存引擎压缩包和 Steam 安装程序。更换环境不会自动迁移本地存档。删除环境前，请备份存档并检查 Steam 云同步状态。

## Windows 游戏如何运行

SwiftUI 界面调用随 App 打包的 `swellfun` 命令行工具。它选择 Wine 引擎和环境，启动 Windows 版 Steam，再由 Steam 启动游戏。Wine 提供 Windows API 兼容层，Rosetta 在 Apple Silicon 上执行 Intel 指令。无需安装完整的 Windows 系统。

在默认 WineCX 环境中，启动器为 Steam 和《Kena》分别配置图形库。

| 进程 | 图形路径 | 配置位置 |
| --- | --- | --- |
| Steam 网页界面 | DXVK、Wine 自带的 DXGI 和 GPU 合成 | Steam 目录下的 `bin/cef/cef.win64/` |
| 《Kena》64 位游戏进程 | D3D11 → DXMT → Metal | 游戏目录下的 `Kena/Binaries/Win64/` |

这两个配置使用引擎自带的 DLL，保留环境的系统 DLL。其他游戏的表现取决于图形 API、媒体组件、运行库和反作弊要求。SwellFun 不收集 Steam 密码，也不绕过授权或反作弊。

## 常见问题

### Steam 登录窗口黑屏

先正常退出 Windows 版 Steam，再从 SwellFun 打开。若在 macOS 26 或更高版本上仍使用旧的 `steam` 环境，在仓库根目录执行 `bash scripts/setup.sh`，然后重新打开 SwellFun。脚本会选用 `steam-cx` 并保留旧环境。可在 Steam 目录下的 `logs/webhelper_gpu.txt` 查看 GPU 合成状态。

### 《Kena》提示缺少 D3D11 设备，或有菜单和声音但背景全黑

本机测试中，使用 DXVK 后游戏能创建设备，但 3D 背景仍然黑屏。改用 DXMT 后画面恢复。旧版用户请正常退出 Windows 版 Steam，重新双击 **SwellFun.command** 构建新版，再从 SwellFun 启动《Kena》。这样 Steam 和游戏都会使用新的 DLL 加载顺序。

启动器只为默认库中已安装的 App ID `1954200` 自动配置 DXMT。它会在 `Kena-Win64-Shipping.exe` 旁放置 `d3d10core.dll`、`d3d11.dll` 和 `dxgi.dll`。升级时只替换与旧配置所用 DXVK 完全一致的前两个文件。遇到其他版本或符号链接会停止，请先检查提示中的路径和已安装的模组。

默认启动参数为 `-dx11`，分辨率由游戏决定。可在仓库根目录复现本机的窗口模式测试。

```sh
.build/release/swellfun steam play 1954200 -- -dx11 -windowed -ResX=1280 -ResY=720
```

### 游戏下载慢，或列表中看不到游戏

在 Windows 版 Steam 的下载页查看网络速度、磁盘活动和队列。SwellFun 顶部的进度条只反映 Steam 客户端更新。游戏列表只读取默认库的本地清单，不枚举外部库或账号拥有的全部游戏。下载完成后可按 **⌘R** 刷新。

### 安装失败或需要查看日志

点击 **查看日志** 打开 `logs/`，按环境名查找日志，例如 `steam-cx.log`。下载中断后可重新运行安装脚本。校验值不匹配时脚本会停止，请核实下载来源和版本。若环境初始化不完整，先保留目录并查看日志，再按[命令行指南](docs/CLI.md)创建另一个环境。

## 开发与验证

```sh
swift test
bash scripts/smoke-mock.sh
bash scripts/build-app.sh
# 需要已经安装 Steam 的真实 Wine 环境
bash scripts/smoke-wine.sh
```

- `SwellFunCore` 管理引擎、环境、图形库和 Steam 清单。单元测试覆盖安装恢复、DLL 校验和《Kena》配置迁移等行为。
- `SwellFunCLI` 处理命令和进程调用。模拟测试使用临时目录和模拟 Wine，验证安装、更新、参数传递和失败处理。
- `SwellFunDesktop` 提供 SwiftUI 界面。构建脚本会打包 CLI 和安装脚本，完成本地签名和验证。
- 真实环境测试运行 32 位和 64 位 `cmd /c ver` 并读取游戏清单。它不会登录、下载或启动游戏。画面、声音和输入需要进入游戏验证。

[命令行与自定义引擎](docs/CLI.md) · [GPL-3.0-only 许可证](LICENSE) · [第三方组件说明](THIRD_PARTY_NOTICES.md)
