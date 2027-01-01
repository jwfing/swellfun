# SwellFun 命令行指南

[返回使用说明](../README.md)

以下命令在仓库根目录执行。桌面版与 CLI 共用数据目录和默认 Steam 环境。已用桌面版完成安装的用户可直接查看当前环境。

## 常用命令

```sh
# 首次使用命令行安装时运行。此脚本也会编译 CLI
bash scripts/setup.sh

CLI=.build/release/swellfun
"$CLI" --help
"$CLI" steam current
"$CLI" doctor --bottle "$("$CLI" steam current)"
"$CLI" steam open
```

CLI 会等待所启动的 Wine 进程退出。Steam 更新时可能启动另一个进程。若终端仍被占用，可在仓库根目录打开第二个终端。

```sh
CLI=.build/release/swellfun
"$CLI" steam games
"$CLI" steam play 1954200
"$CLI" logs --bottle "$("$CLI" steam current)" --tail 100
```

`steam play` 接收十进制 App ID，授权与安装由 Steam 确认。`--` 后的参数按原顺序传给目标程序。游戏启动请求成功只说明命令已返回。

```sh
"$CLI" steam open -- -silent
"$CLI" steam play 1954200 -- -windowed -ResX=1280 -ResY=720
```

## 管理多套环境

无参数的 `scripts/setup.sh` 会选择与系统匹配的默认环境。重复运行可复用同一引擎和已初始化的环境。脚本会校验下载文件的 SHA-256，并保留未完成的下载以便续传。哈希不匹配时，请核对脚本中的版本和来源。若 Valve 更新了安装程序，可核实来源后按下文手动安装。

指定新名称可以另建一套环境。脚本带名称时保留原来的默认选择。

```sh
bash scripts/setup.sh second
CLI=.build/release/swellfun
"$CLI" runtime list
"$CLI" bottle list
"$CLI" steam open --bottle second
```

用 `steam use second` 将已装好 Steam 的环境设为默认。用 `steam use steam-cx` 切回已安装的 WineCX 环境。桌面版重新获得焦点或点击「刷新」后会读取新选择。也可对单次 `steam install`、`open`、`games`、`play` 指定 `--bottle ID`。

如遇初始化失败，先保留原目录并检查日志。安装器会拒绝重用不完整的环境，或覆盖指向其他引擎的配置。优先在游戏和 Steam 内正常退出。`bottle stop ID` 会终止该环境的 Wine 服务，可能丢失未保存的进度。

## 自备 Wine 引擎

准备支持 x86 和 x64 Windows 程序的 macOS Wine 引擎，并从 [Valve 官网](https://store.steampowered.com/about/) 获取 Windows 版 `SteamSetup.exe`。将下面的引擎路径换成实际的 App、根目录或包含 `wine` 和 `wineserver` 的目录。

```sh
swift build -c release
CLI=.build/release/swellfun
"$CLI" setup --engine "/path/to/Wine.app" --runtime local --bottle custom \
  --installer "$HOME/Downloads/SteamSetup.exe"
"$CLI" steam open --bottle custom
```

`setup` 依次注册引擎、创建 WineD3D 环境、静默安装 Steam。省略 `--runtime` 和 `--bottle` 时分别使用 `local` 和 `steam`。已经装好 Steam 时可省略 `--installer`。注册会执行 `wine --version` 并记录绝对路径，请仅使用可信引擎，注册后保留原位置。

如果需要分步检查或交互式安装，可改用以下流程。关闭记事本后继续，安装 Steam 时保留默认路径。

```sh
"$CLI" runtime import stable "/Applications/Wine Stable.app"
"$CLI" doctor --runtime stable
"$CLI" bottle create baseline --runtime stable
"$CLI" run baseline notepad
"$CLI" steam install --bottle baseline --installer "$HOME/Downloads/SteamSetup.exe"
"$CLI" steam open --bottle baseline
```

## 图形配置的作用范围

**默认 WineCX 环境**使用 `wined3d` 作为基础后端。在受管理的 `engines/winecx-4.9.1/Libraries/Wine/bin` 下，启动器会额外为 Steam 界面配置 DXVK，为《Kena》配置 DXMT。两个进程优先加载程序目录的 D3D 库，缺少时回退到 Wine 内置实现。更新启动器后需正常退出旧的 Windows Steam 进程一次，游戏才能继承新加载顺序。

`doctor` 中的 `DXMT DLLs registered` 和 `DXVK DLLs registered` 仅表示注册引擎时是否传入了全环境图形库目录。即使两项都是 `no`，上述按程序配置的 DLL 仍可生效。

《Kena》默认补充 `-dx11`。显式传入 `-dx11` 或 `-d3d11` 时不会重复添加。传入 `-dx12`、`-d3d12`、`-vulkan` 或 `-opengl` 会跳过本次游戏配置，保留已放置的 DLL。这些参数不代表相应后端已通过验证。

**实验性全环境后端**仅在创建新环境时配置。需要与 macOS Wine 引擎匹配的图形库以及引擎提供的原生支持，例如 DXMT 的 winemetal 或 DXVK 的 Vulkan 支持。不要直接套用 Linux 版 DXVK。每个目录都要同时提供 `x64/` 与 `x32/`（或 `x86/`）两种架构。

| 后端 | 每种架构需要的 DLL |
| --- | --- |
| `dxmt` | `d3d10core.dll`、`d3d11.dll`、`dxgi.dll` |
| `dxvk` | `d3d9.dll`、`d3d10core.dll`、`d3d11.dll`、`dxgi.dll` |

```sh
"$CLI" runtime import cx-dxmt "$HOME/Engines/winecx/Libraries/Wine/bin" \
  --dxmt "$HOME/Engines/winecx/Libraries/DXMT"
"$CLI" bottle create steam-dxmt --runtime cx-dxmt --backend dxmt
"$CLI" steam install --bottle steam-dxmt --installer "$HOME/Downloads/SteamSetup.exe"
"$CLI" steam open --bottle steam-dxmt
```

试用 DXVK 时请用另一个引擎 ID、`--dxvk DIR` 和新环境的 `--backend dxvk`。创建过程会校验 PE 架构并向新环境的 `system32` 和 `syswow64` 放置文件。它不会安装原生桥接库或验证驱动特性。当前版本不提供 D3DMetal 或 DX12 自动配置。

## 数据目录与诊断

默认根目录为 `~/Library/Application Support/SwellFun/`。可在运行安装脚本和 CLI 前设置 `SWELLFUN_HOME` 为同一个绝对路径，以便进行独立测试。

```text
downloads/                    引擎压缩包和 Windows Steam 安装程序
engines/                      已解压的引擎
runtimes/<id>.json            引擎注册信息
steam-bottle.json             默认环境选择，文件不存在时使用 steam
bottles/<id>/bottle.json      环境与引擎的关联信息
bottles/<id>/prefix/          Wine 前缀，包含 drive_c 和注册表
logs/<id>.log                 进程输出和启动记录
```

默认关闭 Wine 调试输出。若需要复现启动问题，先退出正在运行的 Windows Steam，再开启临时调试日志。

```sh
CLI=.build/release/swellfun
SWELLFUN_WINEDEBUG=+timestamp,+seh "$CLI" steam open
"$CLI" logs --bottle "$("$CLI" steam current)" --tail 200
```

Steam 安装目录中的 `logs/bootstrap_log.txt` 记录客户端更新，`logs/gameprocess_log.txt` 记录游戏进程启动和退出。更新程序有时会返回退出码 42，启动器只有在本次新增日志确认更新交接时才将其视为成功。

调试日志可能较大，分享前请检查个人路径、账号信息和游戏诊断内容。各环境分别保存数据，Windows 程序仍可能访问当前 macOS 用户可读写的文件。
