# 《Kena: Bridge of Spirits》2.08 图形后端基准

2027-01-01 · Mac mini · Apple M5 Pro（16 核 GPU）· macOS 27.2.1（26B131）· Rosetta · WineCX 4.9.1（Wine 11.23）· SwellFun `d2ad37c`

## 主菜单结果

每轮取 60 秒连续的动态主菜单，使用相同的 DX11 模式和 1280 × 720 窗口。比较两种后端时优先看第 2、3 轮，两轮使用相同的 Steam 网页合成设置和临时环境。第 1 轮保留日常配置，供后续版本回归使用。

| 轮次 | 游戏后端 | Steam 网页合成 | 呈现帧数 | 平均 FPS | 平均帧间隔 | 整机 GPU 平均占用 |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| 1 · 日常基准 | DXMT | DXVK 硬件合成 | 4,042 | 67.37 | 14.85 ms | 54.4% |
| 2 · 对照 | D3DMetal 3.0 | 软件合成 | 4,089 | 68.15 | 14.67 ms | 97.8% |
| 3 · 对照 | DXMT | 软件合成 | 3,863 | 64.39 | 15.53 ms | 55.5% |

同样关闭 Steam 网页 GPU 合成后，D3DMetal 比 DXMT 平均高 3.76 FPS（5.8%），平均帧间隔缩短 0.86 ms，整机 GPU 占用高 42.3 个百分点。两种后端的菜单背景都能正常显示。

## 测试方法

- 使用 Steam App ID `1954200`，启动参数为 `-dx11 -windowed -ResX=1280 -ResY=720`。Metal 图层报告的尺寸为 1280 × 720，像素格式为 RGB10A2Unorm。游戏设置为 100% 渲染比例，各项 `sg.*Quality` 画质等级为 3，关闭动态分辨率和垂直同步，`FrameRateLimit=0`。
- DXMT 使用 WineCX 随附的游戏目录 DLL 和 `winemetal.so`。D3DMetal 使用 [Gcenx 的 GPTK 3.0-3 构建](https://github.com/Gcenx/game-porting-toolkit/releases/tag/Game-Porting-Toolkit-3.0-3)中的 Apple 组件。已核对[压缩包 SHA-256](https://github.com/Gcenx/homebrew-wine/blob/master/Casks/game-porting-toolkit.rb)及 Apple 签名，并在游戏进程中确认 `D3DMetal.framework` 和 `libd3dshared.dylib` 已加载。
- D3DMetal 测试副本中，Steam 使用 DXVK 合成时报告 `EGL_BAD_ALLOC`，因此第 2、3 轮都加了 Steam 参数 `-cef-disable-gpu`。游戏仍使用 Metal 硬件渲染。D3DMetal 仅用于这次测试，启动器仍然默认给《Kena》配置 DXMT。
- 使用 macOS 自带的 `metalperftrace listen --json --pid <游戏进程号>`，仅统计 `Kena-Win64-Shipping.exe` 对应的 Metal 图层。取场景稳定后的连续区间，排除开场、切换场景和采集间断。帧率按呈现帧总数除以总秒数计算。帧时间取 `Frame-On-Glass Interval Stats` 中的平均帧间隔，按每段间隔数加权。未将跳过的帧计入呈现帧数。
- 每秒从 `ioreg -r -c IOAccelerator -d 1 -l` 读取一次 `Device Utilization %`，对窗口内的 60 个样本取算术平均。该计数器包含桌面和其他进程，不能据此推断某个游戏进程的独占负载、功耗或能效。

## 数据文件

[帧率和帧间隔](frames.csv)保留 Metal 提供的分段统计，每段通常约 1 秒，部分段落更长或更短。[GPU 采样](gpu.csv)保留独立的时间戳。两份 CSV 均使用 UTC，按下表的标识关联。

| 标识 | 场景 | 本地开始时间（PST） |
| --- | --- | --- |
| `dxmt-menu` | 第 1 轮 | 09:53:10 |
| `d3dmetal-menu` | 第 2 轮 | 10:01:16 |
| `dxmt-control` | 第 3 轮 | 10:03:57 |
| `dxmt-session` | 额外的 DXMT 游玩片段 | 09:51:03 |

额外记录的 60 秒 DXMT 游玩片段平均为 143.77 FPS、6.96 ms 和 66.6% 整机 GPU 占用。游戏场景和操作在变化，缺少同一路线的 D3DMetal 样本，因此不纳入主菜单对比。每套配置只测了一轮，无法确定小幅差距能否稳定复现，也不能据此判断实战帧率或 DX12 表现。
