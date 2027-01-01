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
  swellfun doctor [--runtime ID]
  swellfun runtime import ID PATH [--dxmt DIR] [--dxvk DIR]
  swellfun runtime list
  swellfun bottle create ID --runtime ID [--backend wined3d|dxmt|dxvk]
  swellfun bottle list
  swellfun bottle stop ID
  swellfun run BOTTLE EXE [-- ARG ...]
  swellfun steam install --bottle ID --installer PATH
  swellfun steam open --bottle ID
  swellfun steam games --bottle ID
  swellfun steam play APPID --bottle ID
  swellfun logs --bottle ID [--tail N]

Runtime import registers a trusted local Wine engine in place. It does not copy it.
Steam install uses a Windows installer downloaded from https://store.steampowered.com/about/.
Commands run in the foreground. Use a second Terminal to stop a bottle or inspect logs.
Environment: SWELLFUN_HOME (alternate data directory), SWELLFUN_WINEDEBUG (Wine logging).
"""

struct Arguments {
    let values: [String]
    let positionals: [String]
    let options: [String: String]
    let forwarded: [String]

    init(_ args: [String], allowed: Set<String> = [], passThrough: Bool = false) throws {
        values = args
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
            useServer: Bool = false) throws {
    let runtime = try store.runtime(bottle.runtime)
    try ensureRuntime(runtime)
    let prefix = try store.prefix(bottle.id)
    let log = try store.log(bottle.id)
    try RuntimeSupport.run(useServer ? runtime.wineserver : runtime.wine,
                           args: args,
                           environment: RuntimeSupport.environment(runtime: runtime, prefix: prefix, backend: bottle.backend),
                           log: log, cwd: cwd)
}

func execute(_ args: [String]) throws {
    if args.isEmpty || args == ["--help"] || args == ["help"] || args == ["-h"] {
        print(help)
        return
    }
    if args == ["--version"] { print("0.1.0"); return }

    let store = Store(root: Store.defaultRoot())
    switch args[0] {
    case "doctor":
        let a = try Arguments(Array(args.dropFirst()), allowed: ["--runtime"])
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
        if let id = a.options["--runtime"] {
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
            let bin = try RuntimeSupport.discoverBin(root)
            let dxmt = a.options["--dxmt"].map { fileURL($0).path }
            let dxvk = a.options["--dxvk"].map { fileURL($0).path }
            if let path = dxmt { _ = try Graphics.files(backend: .dxmt, source: fileURL(path)) }
            if let path = dxvk { _ = try Graphics.files(backend: .dxvk, source: fileURL(path)) }
            let candidate = Runtime(id: id, binPath: bin.path, version: "", dxmtPath: dxmt, dxvkPath: dxvk)
            let version = try RuntimeSupport.capture(candidate.wine, args: ["--version"],
                                                      environment: RuntimeSupport.environment(runtime: candidate, prefix: nil))
            guard !version.isEmpty else { throw Failure("Runtime did not report a version.") }
            let runtime = Runtime(id: id, binPath: bin.path, version: version, dxmtPath: dxmt, dxvkPath: dxvk)
            try store.addRuntime(runtime)
            print("Registered " + id + " (" + version + ")")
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
            guard FileManager.default.fileExists(atPath: prefix.appendingPathComponent("system.reg").path),
                  FileManager.default.fileExists(atPath: prefix.appendingPathComponent("drive_c/windows/system32").path),
                  FileManager.default.fileExists(atPath: prefix.appendingPathComponent("drive_c/windows/syswow64").path) else {
                throw Failure("Wine did not produce a complete 64-bit WoW64 prefix. Inspect the log; failed prefix retained.")
            }
            if backend != .wined3d {
                // This freshly created prefix contains no user applications.
                // Stop its Wine server before copying native DLLs.
                try RuntimeSupport.run(runtime.wineserver, args: ["-k"], environment: env, log: log)
                try RuntimeSupport.run(runtime.wineserver, args: ["-w"], environment: env, log: log)
                try Graphics.stage(backend: backend, runtime: runtime, prefix: prefix)
            }
            try store.finishBottle(Bottle(id: id, runtime: runtime.id, backend: backend))
            print("Created bottle " + id + " (" + backend.rawValue + ") at " + prefix.path)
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
        guard args.count >= 2 else { throw Failure("Expected steam install, open, games or play.") }
        let sub = args[1]
        let a = try Arguments(Array(args.dropFirst(2)), allowed: sub == "install" ? ["--bottle", "--installer"] : ["--bottle"])
        try a.count(sub == "play" ? 1 : 0)
        let bottle = try store.bottle(a.require("--bottle"))
        let prefix = try store.prefix(bottle.id)
        switch sub {
        case "install":
            if (try? Steam.executable(prefix: prefix)) != nil {
                throw Failure("Steam is already installed. Use steam open.")
            }
            let installer = try requireFile(a.require("--installer"))
            let machine = try Graphics.peMachine(installer)
            guard machine == 0x014c || machine == 0x8664 else {
                throw Failure("Expected an x86/x64 Windows installer.")
            }
            print("Complete Steam installation in the Windows installer window.")
            try launch(store: store, bottle: bottle, args: [installer.path], cwd: installer.deletingLastPathComponent())
            _ = try Steam.executable(prefix: prefix)
            print("Steam found. Use steam open to launch.")
        case "open":
            let exe = try Steam.executable(prefix: prefix)
            print("Launching Steam; use another Terminal for logs.")
            try launch(store: store, bottle: bottle, args: [exe.path], cwd: exe.deletingLastPathComponent())
        case "games":
            print("Local Steam manifests (not a verified installed/playable list):")
            for game in try Steam.games(prefix: prefix) {
                print(String(game.appID) + "\t" + game.name)
            }
        case "play":
            let id = try parseAppID(a.positionals[0])
            let exe = try Steam.executable(prefix: prefix)
            print("Requesting Steam App ID " + String(id) + ". Steam determines installation and launch status.")
            try launch(store: store, bottle: bottle, args: [exe.path, "-applaunch", String(id)], cwd: exe.deletingLastPathComponent())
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
