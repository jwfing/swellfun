import AppKit
import SwiftUI
import SwellFunCore

@main
struct SwellFunApp: App {
    var body: some Scene {
        Window("SwellFun", id: "library") {
            LibraryView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 680, height: 500)
    }
}

private struct LibraryView: View {
    private let store = Store(root: Store.defaultRoot())
    @State private var games: [SteamGame] = []
    @State private var appID = ""
    @State private var bottleID = "steam"
    @State private var installed = false
    @State private var engine = ""
    @State private var installing = false
    @State private var pending = Set<String>()
    @State private var progress: Double?
    @State private var message = ""
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 26)).foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text("SwellFun").font(.title.bold())
                    Text(engine.isEmpty ? "Windows 版 Steam" : engine)
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if installed {
                    Button("打开 Steam", systemImage: "arrow.up.forward.app") {
                        run(["steam", "open"], label: "Steam")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(pending.contains("Steam"))
                }
            }.padding(24)
            Divider()

            if installed {
                if let progress {
                    HStack {
                        Text("Steam 更新中")
                        ProgressView(value: progress)
                        Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }.font(.callout).padding(.horizontal, 24).padding(.vertical, 10)
                }
                library
            } else {
                ContentUnavailableView {
                    Label(installing ? "正在准备 Windows 环境" : "设置 Windows 版 Steam", systemImage: "shippingbox")
                } description: {
                    Text("下载并校验 Wine 和 Valve 安装程序，创建独立的游戏目录。需要 Rosetta。")
                        .frame(maxWidth: 350)
                } actions: {
                    if installing {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("下载并安装") { run([], label: "安装", setup: true) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
            }
            Divider()
            HStack {
                Text(message.isEmpty ? "默认环境 · \(bottleID)" : message)
                    .lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Button("查看日志", systemImage: "doc.text") {
                    NSWorkspace.shared.open(store.logs)
                }.disabled(!FileManager.default.fileExists(atPath: store.logs.path))
            }
            .font(.callout).padding(.horizontal, 22).padding(.vertical, 12)
        }
        .frame(minWidth: 580, minHeight: 430)
        .onAppear { refresh() }
        .task(id: installed ? bottleID : nil) {
            guard installed, let prefix = try? store.prefix(bottleID) else { return }
            while !Task.isCancelled {
                progress = Steam.updateProgress(prefix: prefix)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !installing { refresh() }
        }
        .alert("操作未完成", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private var library: some View {
        VStack(spacing: 0) {
            HStack {
                Text("本地游戏").font(.headline)
                Text("\(games.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("刷新", systemImage: "arrow.clockwise") { refresh() }
                    .buttonStyle(.borderless).keyboardShortcut("r")
            }.padding(.horizontal, 24).padding(.vertical, 14)
            if games.isEmpty {
                ContentUnavailableView("还没有本地游戏", systemImage: "square.stack.3d.up",
                    description: Text("在 Windows 版 Steam 中下载游戏后，点击刷新。"))
            } else {
                List(games, id: \.appID) { game in
                    HStack(spacing: 12) {
                        Image(systemName: "gamecontroller").foregroundStyle(.secondary).font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(game.name).font(.headline)
                            Text("App ID \(String(game.appID))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("启动", systemImage: "play.fill") { play(game.appID) }
                            .disabled(pending.contains(String(game.appID)))
                    }.padding(.vertical, 6)
                }.listStyle(.inset)
            }
            HStack {
                TextField("Steam App ID", text: $appID).frame(width: 150)
                    .onSubmit { if let id = try? parseAppID(appID) { play(id) } }
                Button("按 ID 启动") { if let id = try? parseAppID(appID) { play(id) } }
                    .disabled((try? parseAppID(appID)) == nil)
                Spacer()
                Text("安装与授权由 Steam 确认").font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }.background(.background)
    }

    private func refresh() {
        do {
            bottleID = try store.steamBottleID()
            guard FileManager.default.fileExists(atPath: try store.bottleDir(bottleID).path) else {
                installed = false
                return
            }
            let bottle = try store.bottle(bottleID)
            let runtime = try store.runtime(bottle.runtime)
            let prefix = try store.prefix(bottle.id)
            try RuntimeSupport.checkPrefix(prefix)
            let usesDXVK = bottle.backend == .wined3d && SteamGraphics.source(store: store, runtime: runtime) != nil
            engine = usesDXVK ? "WineCX  ·  Steam 界面使用 DXVK" : runtime.version + "  ·  " + bottle.backend.rawValue
            installed = (try? Steam.executable(prefix: prefix)) != nil
            games = installed ? try Steam.games(prefix: prefix) : []
        } catch {
            installed = false
            problem = String(describing: error)
        }
    }

    private func play(_ id: UInt32) {
        run(["steam", "play", String(id)], label: String(id))
    }

    private func run(_ args: [String], label: String, setup: Bool = false) {
        guard pending.insert(label).inserted else { return }
        installing = setup
        message = setup ? "正在下载和安装，请保留此窗口…" : "已请求启动 " + label
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        let executable = setup ? URL(fileURLWithPath: "/bin/bash") : contents.appendingPathComponent("MacOS/swellfun")
        let arguments = setup ? [contents.appendingPathComponent("Resources/setup.sh").path] : args + ["--bottle", bottleID]
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    _ = try RuntimeSupport.capture(executable, args: arguments)
                    return nil
                } catch {
                    return String(String(describing: error).suffix(700))
                }
            }.value
            pending.remove(label)
            if setup { installing = false }
            message = failure != nil ? "操作未完成" : (setup ? "安装完成，请打开 Steam" : "启动命令已返回")
            if failure == nil { refresh() }
            problem = failure
        }
    }
}
