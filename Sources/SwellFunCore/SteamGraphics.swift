import Foundation

/// WineCX ships a macOS DXVK build that works with Wine's own DXGI.
/// Stage DLLs beside the process using them, without changing the bottle's system32.
public enum SteamGraphics {
    private static let clientDLLs = ["d3d10core.dll", "d3d11.dll"]

    public static func source(store: Store, runtime: Runtime) -> URL? {
        let libraries = store.root.appendingPathComponent("engines/winecx-4.9.1/Libraries")
        guard runtime.bin.standardizedFileURL.path == libraries.appendingPathComponent("Wine/bin").path else {
            return nil
        }
        return libraries
    }

    public static func prepare(prefix: URL, source: URL) throws {
        let fm = FileManager.default
        let steam = try Steam.executable(prefix: prefix).deletingLastPathComponent()
        let target = steam.appendingPathComponent("bin/cef/cef.win64", isDirectory: true)
        // During the first run, the bootstrapper has not extracted CEF yet.
        for directory in [steam, steam.appendingPathComponent("bin"), target.deletingLastPathComponent(), target] {
            guard directory.resolvingSymlinksInPath().path.hasPrefix(prefix.resolvingSymlinksInPath().path + "/"),
                  (try? fm.destinationOfSymbolicLink(atPath: directory.path)) == nil else {
                throw Failure("Unexpected Steam directory link: " + directory.path)
            }
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            }
        }

        try stage(clientDLLs, from: source.appendingPathComponent("DXVK/x64"), into: target)
    }

    /// Kena.exe bootstraps a second process. Unreal searches for D3D11 next
    /// to that shipping binary, independently of Steam's Chromium helper.
    public static func gameArguments(appID: UInt32, prefix: URL, source: URL,
                                     forwarded: [String]) throws -> [String] {
        guard appID == 1954200 else { return forwarded }
        let explicitAPI = forwarded.map { $0.lowercased() }
        if !Set(explicitAPI).isDisjoint(with: ["-dx12", "-d3d12", "-vulkan", "-opengl"]) {
            return forwarded
        }
        let steam = try Steam.executable(prefix: prefix).deletingLastPathComponent()
        let relative = "steamapps/common/Kena Bridge of Spirits/Kena/Binaries/Win64"
        let target = steam.appendingPathComponent(relative)
        let exe = target.appendingPathComponent("Kena-Win64-Shipping.exe")
        // An uninstalled title should still reach Steam's installation prompt.
        guard FileManager.default.fileExists(atPath: exe.path) else { return forwarded }
        let resolvedSteam = steam.resolvingSymlinksInPath()
        guard resolvedSteam.path.hasPrefix(prefix.resolvingSymlinksInPath().path + "/"),
              target.resolvingSymlinksInPath().path == resolvedSteam.appendingPathComponent(relative).path,
              try exe.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try Graphics.peMachine(exe) == 0x8664 else {
            throw Failure("Unexpected Kena installation path or architecture: " + exe.path)
        }
        let bridge = source.appendingPathComponent("Wine/lib/wine/x86_64-unix/winemetal.so")
        guard FileManager.default.isReadableFile(atPath: bridge.path) else {
            throw Failure("Missing WineCX Metal bridge: " + bridge.path)
        }
        try stage(Backend.dxmt.dlls.map { $0 + ".dll" },
                  from: source.appendingPathComponent("DXMT/x64"), into: target,
                  previousDXVK: source.appendingPathComponent("DXVK/x64"))
        if explicitAPI.contains("-dx11") || explicitAPI.contains("-d3d11") { return forwarded }
        return ["-dx11"] + forwarded
    }

    private static func stage(_ dlls: [String], from source: URL, into target: URL,
                              previousDXVK: URL? = nil) throws {
        let fm = FileManager.default
        var pending: [(URL, URL, URL?)] = []
        for name in dlls {
            let file = source.appendingPathComponent(name)
            let dest = target.appendingPathComponent(name)
            guard try Graphics.peMachine(file) == 0x8664 else {
                throw Failure("Expected 64-bit WineCX library: " + file.path)
            }
            guard (try? fm.destinationOfSymbolicLink(atPath: dest.path)) == nil else {
                throw Failure("Unexpected graphics DLL link: " + dest.path)
            }
            guard fm.fileExists(atPath: dest.path) else {
                pending.append((file, dest, nil))
                continue
            }
            if fm.contentsEqual(atPath: file.path, andPath: dest.path) { continue }
            // The previous Kena profile installed these two exact DXVK files, never DXGI.
            guard clientDLLs.contains(name), let old = previousDXVK?.appendingPathComponent(name),
                  fm.contentsEqual(atPath: old.path, andPath: dest.path) else {
                throw Failure("Refusing to replace an unrelated graphics DLL: " + dest.path)
            }
            pending.append((file, dest, old))
        }
        // Check every destination before changing any files.
        for (file, dest, old) in pending {
            let data = try Data(contentsOf: file)
            if let old {
                guard (try? fm.destinationOfSymbolicLink(atPath: dest.path)) == nil,
                      fm.contentsEqual(atPath: old.path, andPath: dest.path) else {
                    throw Failure("Graphics DLL changed during setup: " + dest.path)
                }
                try data.write(to: dest, options: .atomic)
            } else {
                try data.write(to: dest, options: .withoutOverwriting)
            }
        }
    }

    public static func configure(_ environment: inout [String: String]) {
        // Games inherit the running Steam client's overrides. Prefer local DXGI
        // for DXMT and fall back to Wine's built-in DXGI for the Steam helper.
        environment["WINEDLLOVERRIDES"] = Backend.dxmt.overrides
        environment["DXVK_LOG_LEVEL"] = "none"
    }
}
