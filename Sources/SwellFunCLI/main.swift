import Foundation
import SwellFunCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

let help = """
SwellFun 0.1.0 — Apple Silicon Windows game runner (MVP)

Usage:
  swellfun setup --engine PATH [--installer PATH] [--runtime ID] [--bottle ID]
  swellfun doctor [--runtime ID | --bottle ID]
  swellfun runtime import ID PATH [--dxmt DIR] [--dxvk DIR]
  swellfun runtime list
  swellfun bottle create ID --runtime ID [--backend wined3d|dxmt|dxvk]
  swellfun bottle list
  swellfun bottle stop ID
  swellfun run BOTTLE EXE [-- ARG ...]
  swellfun steam current
  swellfun steam use ID
  swellfun steam install [--bottle ID] --installer PATH
  swellfun steam open [--bottle ID] [-- STEAM_ARG ...]
  swellfun steam games [--bottle ID]
  swellfun steam play APPID [--bottle ID] [-- GAME_ARG ...]
  swellfun logs --bottle ID [--tail N]

Setup defaults to runtime "local" and bottle "steam". Change the Steam default with "steam use ID".
Runtime import registers a trusted local Wine engine in place. It does not copy it.
Steam install uses a Windows installer downloaded from https://store.steampowered.com/about/.
Commands run in the foreground. Use a second Terminal to stop a bottle or inspect logs.
Environment: SWELLFUN_HOME (alternate data directory), SWELLFUN_WINEDEBUG (Wine logging).
"""

struct Arguments {
    let positionals: [String]
    let options: [String: String]
    let forwarded: [String]

    init(_ args: [String], allowed: Set<String> = [], passThrough: Bool = false) throws {
        var p: [String] = []
        var o: [String: String] = [:]
        var f: [String] = []
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--", passThrough {
                f = Array(args.dropFirst(index + 1))
                break
            }
            if arg.hasPrefix("-") {
                guard allowed.contains(arg), o[arg] == nil, index + 1 < args.count,
                      !args[index + 1].hasPrefix("--") else {
                    throw Failure("Unknown, repeated or incomplete option: " + arg)
                }
                o[arg] = args[index + 1]
                index += 2
            } else {
                p.append(arg)
                index += 1
            }
        }
        positionals = p; options = o; forwarded = f
    }
    func require(_ option: String) throws -> String {
        guard let value = options[option] else { throw Failure("Required option: " + option) }
        return value
    }
    func count(_ expected: Int) throws {
        guard positionals.count == expected else { throw Failure("Invalid number of arguments. Run swellfun --help.") }
    }
}

func fileURL(_ path: String) -> URL {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
}
func requireFile(_ path: String) throws -> URL {
    let url = fileURL(path)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
        throw Failure("File does not exist: " + url.path)
    }
    return url
}
func ensureRuntime(_ runtime: Runtime) throws {
    guard FileManager.default.isExecutableFile(atPath: runtime.wine.path),
          FileManager.default.isExecutableFile(atPath: runtime.wineserver.path) else {
        throw Failure("Registered runtime is missing or no longer executable: " + runtime.binPath)
    }
}
func launch(store: Store, bottle: Bottle, args: [String], cwd: URL? = nil,
            useServer: Bool = false, steamClient: Bool = false) throws {
    let runtime = try store.runtime(bottle.runtime)
    try ensureRuntime(runtime)
    let prefix = try store.prefix(bottle.id)
    try RuntimeSupport.checkPrefix(prefix)
    let log = try store.log(bottle.id)
    let update = steamClient ? Steam.UpdateLog(prefix: prefix) : nil
    var environment = RuntimeSupport.environment(runtime: runtime, prefix: prefix, backend: bottle.backend)
    var arguments = args
    if steamClient, bottle.backend == .wined3d,
       let source = SteamGraphics.source(store: store, runtime: runtime) {
        try SteamGraphics.prepare(prefix: prefix, source: source)
        SteamGraphics.configure(&environment)
        environment["DXMT_LOG_PATH"] = log.deletingLastPathComponent().path
        if !args.contains("-cef-disable-gpu") && !args.contains("-cef-force-gpu") {
            arguments.insert("-cef-force-gpu", at: 1)
        }
    }
    try RuntimeSupport.run(useServer ? runtime.wineserver : runtime.wine,
                           args: arguments, environment: environment,
                           log: log, cwd: cwd) { status in
        guard status == 42, update?.didRelaunch() == true else { return false }
        print("Steam completed an update and requested a restart.")
        return true
    }
}

func register(_ store: Store, id: String, root: URL, dxmt: String? = nil, dxvk: String? = nil) throws {
    let bin = try RuntimeSupport.discoverBin(root)
    if let path = dxmt { _ = try Graphics.files(backend: .dxmt, source: fileURL(path)) }
    if let path = dxvk { _ = try Graphics.files(backend: .dxvk, source: fileURL(path)) }
    let candidate = Runtime(id: id, binPath: bin.path, version: "", dxmtPath: dxmt, dxvkPath: dxvk)
    let version = try RuntimeSupport.capture(candidate.wine, args: ["--version"],
                                              environment: RuntimeSupport.environment(runtime: candidate, prefix: nil))
    guard !version.isEmpty else { throw Failure("Runtime did not report a version.") }
    let runtime = Runtime(id: id, binPath: bin.path, version: version, dxmtPath: dxmt, dxvkPath: dxvk)
    try store.addRuntime(runtime)
    print("Registered " + id + " (" + version + ")")
}

func createBottle(_ store: Store, id: String, runtime: Runtime, backend: Backend) throws {
    if backend != .wined3d {
        guard let p = runtime.graphicsPath(backend) else {
            throw Failure("Register a matching " + backend.rawValue + " DLL directory first.")
        }
        _ = try Graphics.files(backend: backend, source: fileURL(p))
    }
    try store.reserveBottle(id)
    let prefix = try store.prefix(id)
    let log = try store.log(id)
    var env = RuntimeSupport.environment(runtime: runtime, prefix: prefix)
    env["WINEARCH"] = "win64"
    print("Initializing " + id + " (log: " + log.path + ")")
    try RuntimeSupport.run(runtime.wine, args: ["wineboot", "--init"], environment: env, log: log)
    // wineboot can exit before wineserver flushes system.reg. Wait on this
    // new prefix only, including before replacing any built-in graphics DLLs.
    try RuntimeSupport.run(runtime.wineserver, args: ["-w"], environment: env, log: log)
    try RuntimeSupport.checkPrefix(prefix)
    if backend != .wined3d {
        try Graphics.stage(backend: backend, runtime: runtime, prefix: prefix)
    }
    try store.finishBottle(Bottle(id: id, runtime: runtime.id, backend: backend))
    print("Created bottle " + id + " (" + backend.rawValue + ") at " + prefix.path)
}

func installSteam(_ store: Store, bottle: Bottle, path: String, silent: Bool) throws {
    let prefix = try store.prefix(bottle.id)
    if (try? Steam.executable(prefix: prefix)) != nil {
        throw Failure("Steam is already installed. Use steam open.")
    }
    let installer = try requireFile(path)
    let machine = try Graphics.peMachine(installer)
    guard machine == 0x014c || machine == 0x8664 else {
        throw Failure("Expected an x86/x64 Windows installer.")
    }
    print(silent ? "Installing Windows Steam..." : "Complete Steam installation in the Windows installer window.")
    try launch(store: store, bottle: bottle, args: [installer.path] + (silent ? ["/S"] : []), cwd: installer.deletingLastPathComponent())
    _ = try Steam.executable(prefix: prefix)
    if !silent { print("Steam found. Use steam open to launch.") }
}

func execute(_ args: [String]) throws {
    if args.isEmpty || args == ["--help"] || args == ["help"] || args == ["-h"] {
        print(help)
        return
    }
    if args == ["--version"] { print("0.1.0"); return }

    let store = Store(root: Store.defaultRoot())
    switch args[0] {
    case "setup":
        let a = try Arguments(Array(args.dropFirst()), allowed: ["--engine", "--runtime", "--installer", "--bottle"])
        try a.count(0)
        let setup = try Setup(store: store, id: a.options["--bottle"] ?? "steam",
                              runtimeID: a.options["--runtime"] ?? "local", engine: fileURL(a.require("--engine")))
        for _ in 0..<4 {
            switch try setup.nextStep() {
            case .register:
                try register(store, id: setup.runtimeID, root: setup.bin)
            case .initialize:
                try createBottle(store, id: setup.id, runtime: store.runtime(setup.runtimeID), backend: .wined3d)
            case .install:
                try installSteam(store, bottle: store.bottle(setup.id), path: a.require("--installer"), silent: true)
            case .ready:
                print("Steam executable found. Run swellfun steam open --bottle " + setup.id)
                return
            }
        }
        throw Failure("Setup did not finish. Check the bottle log.")
    case "doctor":
        let a = try Arguments(Array(args.dropFirst()), allowed: ["--runtime", "--bottle"])
        try a.count(0)
        print("Data directory: " + store.root.path)
        print("OS: " + ProcessInfo.processInfo.operatingSystemVersionString)
        #if os(macOS) && arch(arm64)
        print("Host: Apple Silicon (ARM64)")
        do {
            _ = try RuntimeSupport.capture(URL(fileURLWithPath: "/usr/bin/arch"), args: ["-x86_64", "/usr/bin/true"])
            print("Rosetta: available")
        } catch {
            print("Rosetta: unavailable or disabled. For x86_64 engines, install using Apple's documented method.")
        }
        #else
        print("Host: not native ARM64 macOS. Wine gaming is not supported here.")
        #endif
        var runtimeID = a.options["--runtime"]
        if let id = a.options["--bottle"] {
            guard runtimeID == nil else { throw Failure("Choose either --runtime or --bottle.") }
            let bottle = try store.bottle(id)
            let prefix = try store.prefix(id)
            print("Bottle: \(id) (\(bottle.backend.rawValue))")
            print("Log: " + (try store.log(id).path))
            try RuntimeSupport.checkPrefix(prefix)
            print("WoW64 prefix: " + prefix.path)
            print("Steam: " + ((try? Steam.executable(prefix: prefix).path) ?? "not installed"))
            runtimeID = bottle.runtime
        }
        if let id = runtimeID {
            let runtime = try store.runtime(id)
            try ensureRuntime(runtime)
            let output = try RuntimeSupport.capture(runtime.wine, args: ["--version"],
                                                    environment: RuntimeSupport.environment(runtime: runtime, prefix: nil))
            print("Runtime version: " + output)
            print("Wine: " + runtime.wine.path)
            print("DXMT DLLs registered: " + (runtime.dxmtPath == nil ? "no" : "yes"))
            print("DXVK DLLs registered: " + (runtime.dxvkPath == nil ? "no" : "yes"))
        }
    case "runtime":
        guard args.count >= 2 else { throw Failure("Expected runtime import or list.") }
        switch args[1] {
        case "import":
            let a = try Arguments(Array(args.dropFirst(2)), allowed: ["--dxmt", "--dxvk"])
            try a.count(2)
            let id = a.positionals[0]
            try validateID(id)
            let root = fileURL(a.positionals[1])
            try register(store, id: id, root: root, dxmt: a.options["--dxmt"].map { fileURL($0).path },
                         dxvk: a.options["--dxvk"].map { fileURL($0).path })
        case "list":
            let a = try Arguments(Array(args.dropFirst(2)))
            try a.count(0)
            for runtime in try store.listRuntimes() {
                print(runtime.id + "\t" + runtime.version + "\t" + runtime.binPath)
            }
        default: throw Failure("Unknown runtime command.")
        }
    case "bottle":
        guard args.count >= 2 else { throw Failure("Expected bottle create, list or stop.") }
        switch args[1] {
        case "create":
            let a = try Arguments(Array(args.dropFirst(2)), allowed: ["--runtime", "--backend"])
            try a.count(1)
            let id = a.positionals[0]
            try validateID(id)
            let runtime = try store.runtime(a.require("--runtime"))
            try ensureRuntime(runtime)
            guard let backend = Backend(rawValue: a.options["--backend"] ?? "wined3d") else {
                throw Failure("Unknown graphics backend (wined3d, dxmt, dxvk).")
            }
            try createBottle(store, id: id, runtime: runtime, backend: backend)
        case "list":
            let a = try Arguments(Array(args.dropFirst(2)))
            try a.count(0)
            for bottle in try store.listBottles() {
                print(bottle.id + "\t" + bottle.runtime + "\t" + bottle.backend.rawValue)
            }
        case "stop":
            let a = try Arguments(Array(args.dropFirst(2)))
            try a.count(1)
            let bottle = try store.bottle(a.positionals[0])
            print("Stopping processes in " + bottle.id + " only. Unsaved game progress may be lost.")
            try launch(store: store, bottle: bottle, args: ["-k"], useServer: true)
        default: throw Failure("Unknown bottle command.")
        }
    case "run":
        let a = try Arguments(Array(args.dropFirst()), passThrough: true)
        try a.count(2)
        let bottle = try store.bottle(a.positionals[0])
        // Accept Wine built-in program names such as notepad, plus explicit EXE paths.
        let raw = a.positionals[1]
        if raw.contains("/") || raw.hasPrefix("~") {
            let exe = try requireFile(raw)
            try launch(store: store, bottle: bottle, args: [exe.path] + a.forwarded, cwd: exe.deletingLastPathComponent())
        } else {
            try launch(store: store, bottle: bottle, args: [raw] + a.forwarded)
        }
    case "steam":
        guard args.count >= 2 else { throw Failure("Expected steam current, use, install, open, games or play.") }
        let sub = args[1]
        if sub == "current" {
            guard args.count == 2 else { throw Failure("Expected steam current.") }
            print(try store.steamBottleID())
            return
        }
        if sub == "use" {
            guard args.count == 3 else { throw Failure("Expected steam use ID.") }
            try store.selectSteamBottle(args[2])
            print("Default Steam bottle: " + args[2])
            return
        }
        let a = try Arguments(Array(args.dropFirst(2)), allowed: sub == "install" ? ["--bottle", "--installer"] : ["--bottle"],
                              passThrough: sub == "open" || sub == "play")
        try a.count(sub == "play" ? 1 : 0)
        let bottle = try store.bottle(a.options["--bottle"] ?? store.steamBottleID())
        let prefix = try store.prefix(bottle.id)
        switch sub {
        case "install":
            try installSteam(store, bottle: bottle, path: a.require("--installer"), silent: false)
        case "open":
            let exe = try Steam.executable(prefix: prefix)
            print("Launching Steam; use another Terminal for logs.")
            try launch(store: store, bottle: bottle, args: [exe.path] + a.forwarded, cwd: exe.deletingLastPathComponent(), steamClient: true)
        case "games":
            print("Local Steam manifests (not a verified installed/playable list):")
            for game in try Steam.games(prefix: prefix) {
                print(String(game.appID) + "\t" + game.name)
            }
        case "play":
            let id = try parseAppID(a.positionals[0])
            let exe = try Steam.executable(prefix: prefix)
            var gameArgs = a.forwarded
            if bottle.backend == .wined3d,
               let source = try SteamGraphics.source(store: store, runtime: store.runtime(bottle.runtime)) {
                gameArgs = try SteamGraphics.gameArguments(appID: id, prefix: prefix, source: source,
                                                           forwarded: gameArgs)
            }
            print("Requesting Steam App ID " + String(id) + ". Steam determines installation and launch status.")
            try launch(store: store, bottle: bottle, args: [exe.path, "-applaunch", String(id)] + gameArgs,
                       cwd: exe.deletingLastPathComponent(), steamClient: true)
        default: throw Failure("Unknown steam command.")
        }
    case "logs":
        let a = try Arguments(Array(args.dropFirst()), allowed: ["--bottle", "--tail"])
        try a.count(0)
        let id = try a.require("--bottle")
        let log = try store.log(id)
        guard let tail = Int(a.options["--tail"] ?? "80"), (1...10000).contains(tail) else {
            throw Failure("Tail must be 1–10000.")
        }
        guard FileManager.default.fileExists(atPath: log.path) else { throw Failure("No log found: " + log.path) }
        print(try RuntimeSupport.capture(URL(fileURLWithPath: "/usr/bin/tail"), args: ["-n", String(tail), log.path]))
    default:
        throw Failure("Unknown command: " + args[0])
    }
}

do {
    try execute(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data(("swellfun: " + String(describing: error) + "\n").utf8))
    exit(1)
}
