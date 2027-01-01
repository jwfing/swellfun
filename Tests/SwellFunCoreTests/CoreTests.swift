import Foundation
import XCTest
@testable import SwellFunCore

final class CoreTests: XCTestCase {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testIdentifiersAndAppIDs() throws {
        XCTAssertNoThrow(try validateID("steam-main_1"))
        for invalid in ["", "..", "../test", "Steam", "a/b", "-a", "a b", "é"] {
            XCTAssertThrowsError(try validateID(invalid))
        }
        XCTAssertEqual(try parseAppID("620"), 620)
        for invalid in ["0", "-1", "1;ls", "4294967296", "+1"] {
            XCTAssertThrowsError(try parseAppID(invalid))
        }
    }

    func testRuntimeAndBottleRegistry() throws {
        let store = Store(root: try temporary())
        let runtime = Runtime(id: "test", binPath: "/temp/bin", version: "wine-test")
        try store.addRuntime(runtime)
        XCTAssertEqual(try store.listRuntimes().map(\.id), ["test"])
        XCTAssertThrowsError(try store.addRuntime(runtime))
        try store.reserveBottle("steam")
        XCTAssertTrue(try store.listBottles().isEmpty)
        let bottle = Bottle(id: "steam", runtime: "test", backend: .wined3d)
        try store.finishBottle(bottle)
        XCTAssertEqual(try store.bottle("steam").runtime, "test")
        XCTAssertEqual(try store.listBottles().map(\.id), ["steam"])
        XCTAssertThrowsError(try store.reserveBottle("steam"))
        XCTAssertThrowsError(try store.prefix("../escape"))
    }

    func testEnvironmentDoesNotInheritAnotherBottle() {
        let runtime = Runtime(id: "test", binPath: "/engine/bin", version: "wine-test")
        let env = RuntimeSupport.environment(runtime: runtime, prefix: URL(fileURLWithPath: "/fresh/prefix"),
                                             backend: .dxmt,
                                             base: ["PATH": "/usr/bin", "WINEPREFIX": "/old",
                                                    "WINEDLLOVERRIDES": "bad", "WINEARCH": "win32",
                                                    "DXVK_CONFIG": "bad", "SWELLFUN_WINEDEBUG": "+timestamp"])
        XCTAssertEqual(env["WINEPREFIX"], "/fresh/prefix")
        XCTAssertEqual(env["WINESERVER"], "/engine/bin/wineserver")
        XCTAssertEqual(env["PATH"], "/engine/bin:/usr/bin")
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "d3d10core,d3d11,dxgi=n,b")
        XCTAssertEqual(env["WINEDEBUG"], "+timestamp")
        XCTAssertNil(env["WINEARCH"])
        XCTAssertNil(env["DXVK_CONFIG"])
    }

    func testManifest() {
        let input = """
        "AppState"
        {
            "appid" "620"
            "name" "Portal 2"
            "InstalledDepots"
            {
                "name" "not the game"
            }
        }
        """
        XCTAssertEqual(Steam.parseManifest(input, expected: 620)?.name, "Portal 2")
        XCTAssertNil(Steam.parseManifest(input, expected: 621))
        XCTAssertNil(Steam.parseManifest("\"AppState\" {", expected: 620))
    }

    private func fakePE(machine: UInt16) -> Data {
        var data = Data(repeating: 0, count: 72)
        data[0] = 0x4d; data[1] = 0x5a
        data[60] = 64
        data[64] = 0x50; data[65] = 0x45
        data[68] = UInt8(machine & 0xff); data[69] = UInt8(machine >> 8)
        return data
    }

    func testPEArchitectureAndGraphicsStaging() throws {
        let base = try temporary()
        let source = base.appendingPathComponent("dlls")
        let prefix = base.appendingPathComponent("prefix")
        let fm = FileManager.default
        for (arch, machine) in [("x64", UInt16(0x8664)), ("x32", UInt16(0x014c))] {
            let dir = source.appendingPathComponent(arch)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for dll in Backend.dxmt.dlls {
                try fakePE(machine: machine).write(to: dir.appendingPathComponent(dll + ".dll"))
            }
        }
        XCTAssertEqual(try Graphics.files(backend: .dxmt, source: source).count, 6)
        for name in ["system32", "syswow64"] {
            try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/windows/" + name), withIntermediateDirectories: true)
        }
        let shared = base.appendingPathComponent("shared.dll")
        try Data("shared".utf8).write(to: shared)
        let dll = prefix.appendingPathComponent("drive_c/windows/system32/d3d11.dll")
        try fm.createSymbolicLink(at: dll, withDestinationURL: shared)
        let runtime = Runtime(id: "test", binPath: "/bin", version: "test", dxmtPath: source.path)
        try Graphics.stage(backend: .dxmt, runtime: runtime, prefix: prefix)
        XCTAssertEqual(try Data(contentsOf: shared), Data("shared".utf8))
        XCTAssertEqual(try Graphics.peMachine(dll), 0x8664)
        try fakePE(machine: 0x014c).write(to: source.appendingPathComponent("x64/d3d11.dll"))
        XCTAssertThrowsError(try Graphics.files(backend: .dxmt, source: source))
    }

    func testRuntimeDiscoveryAndProcess() throws {
        let root = try temporary()
        let bin = root.appendingPathComponent("Libraries/Wine/bin")
        let fm = FileManager.default
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["wine", "wineserver"] {
            let url = bin.appendingPathComponent(name)
            try Data("#!/bin/sh\nprintf 'mock-wine\\n'\n".utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        XCTAssertEqual(try RuntimeSupport.discoverBin(root).path, bin.path)
        XCTAssertEqual(try RuntimeSupport.capture(bin.appendingPathComponent("wine"), args: ["--version"]), "mock-wine")
    }

    func testSetupResumesAndProtectsExistingBottles() throws {
        let root = try temporary()
        let store = Store(root: root.appendingPathComponent("data"))
        let fm = FileManager.default
        for name in ["wine", "wineserver"] {
            let url = root.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let setup = try Setup(store: store, id: "steam", runtimeID: "local", engine: root)
        XCTAssertEqual(try setup.nextStep(), .register)
        try store.addRuntime(Runtime(id: "local", binPath: root.path, version: "test"))
        XCTAssertEqual(try setup.nextStep(), .initialize)
        try store.reserveBottle("steam")
        XCTAssertThrowsError(try setup.nextStep())
        try store.finishBottle(Bottle(id: "steam", runtime: "local", backend: .wined3d))
        XCTAssertThrowsError(try setup.nextStep())
        let prefix = try store.prefix("steam")
        for dir in ["windows/system32", "windows/syswow64", "Program Files/Steam"] {
            try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/" + dir), withIntermediateDirectories: true)
        }
        try Data().write(to: prefix.appendingPathComponent("system.reg"))
        XCTAssertEqual(try setup.nextStep(), .install)
        try Data().write(to: prefix.appendingPathComponent("drive_c/Program Files/Steam/Steam.exe"))
        XCTAssertEqual(try setup.nextStep(), .ready)
        let other = try Setup(store: store, id: "steam", runtimeID: "unknown", engine: root)
        XCTAssertThrowsError(try other.nextStep())
    }

    func testSteamGraphicsUsesOnlyManagedCXAndKeepsOtherDLLs() throws {
        let store = Store(root: try temporary())
        let fm = FileManager.default
        let lib = store.root.appendingPathComponent("engines/winecx-4.9.1/Libraries")
        let runtime = Runtime(id: "test", binPath: lib.appendingPathComponent("Wine/bin").path, version: "wine")
        let source = try XCTUnwrap(SteamGraphics.source(store: store, runtime: runtime))
        XCTAssertNil(SteamGraphics.source(store: store, runtime: Runtime(id: "other", binPath: "/bin", version: "wine")))
        let prefix = try store.prefix("test")
        let steam = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        try fm.createDirectory(at: steam, withIntermediateDirectories: true)
        try Data().write(to: steam.appendingPathComponent("Steam.exe"))
        let dxvk = lib.appendingPathComponent("DXVK/x64")
        try fm.createDirectory(at: dxvk, withIntermediateDirectories: true)
        for name in ["d3d11.dll", "d3d10core.dll"] {
            try fakePE(machine: 0x8664).write(to: dxvk.appendingPathComponent(name))
        }
        var environment = [String: String]()
        SteamGraphics.configure(&environment)
        XCTAssertEqual(environment["WINEDLLOVERRIDES"], "d3d10core,d3d11,dxgi=n,b")
        try SteamGraphics.prepare(prefix: prefix, source: source)
        try SteamGraphics.prepare(prefix: prefix, source: source)
        let target = steam.appendingPathComponent("bin/cef/cef.win64")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.path).sorted(), ["d3d10core.dll", "d3d11.dll"])
        let existing = target.appendingPathComponent("d3d11.dll")
        try Data("custom".utf8).write(to: existing)
        XCTAssertThrowsError(try SteamGraphics.prepare(prefix: prefix, source: source))
        XCTAssertEqual(try Data(contentsOf: existing), Data("custom".utf8))
        try fm.removeItem(at: target)
        try fm.createSymbolicLink(at: target, withDestinationURL: store.root)
        XCTAssertThrowsError(try SteamGraphics.prepare(prefix: prefix, source: source))
    }

    func testKenaDXMTIsLocalAndRespectsLaunchOptions() throws {
        let prefix = try temporary()
        let steam = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        let target = steam.appendingPathComponent("steamapps/common/Kena Bridge of Spirits/Kena/Binaries/Win64")
        let source = prefix.appendingPathComponent("Libraries")
        let dxvk = source.appendingPathComponent("DXVK/x64")
        let dxmt = source.appendingPathComponent("DXMT/x64")
        let bridge = source.appendingPathComponent("Wine/lib/wine/x86_64-unix/winemetal.so")
        let fm = FileManager.default
        for dir in [dxvk, dxmt, bridge.deletingLastPathComponent(), steam] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data().write(to: steam.appendingPathComponent("Steam.exe"))
        func prepare(_ args: [String], id: UInt32 = 1954200) throws -> [String] {
            try SteamGraphics.gameArguments(appID: id, prefix: prefix, source: source, forwarded: args)
        }
        XCTAssertEqual(try prepare([]), [])
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let exe = target.appendingPathComponent("Kena-Win64-Shipping.exe")
        try fakePE(machine: 0x8664).write(to: exe)
        XCTAssertEqual(try prepare(["-windowed"], id: 620), ["-windowed"])
        XCTAssertEqual(try prepare(["-DX12"]), ["-DX12"])
        let old = fakePE(machine: 0x8664)
        let new = old + Data("dxmt".utf8)
        let oldDLLs = ["d3d10core.dll", "d3d11.dll"]
        let newDLLs = oldDLLs + ["dxgi.dll"]
        for dll in newDLLs {
            try new.write(to: dxmt.appendingPathComponent(dll))
        }
        XCTAssertThrowsError(try prepare([]))
        try Data().write(to: bridge)
        for dll in oldDLLs {
            try old.write(to: dxvk.appendingPathComponent(dll))
            try old.write(to: target.appendingPathComponent(dll))
        }
        let conflict = target.appendingPathComponent("dxgi.dll")
        try Data("custom".utf8).write(to: conflict)
        XCTAssertThrowsError(try prepare([]))
        for dll in oldDLLs {
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(dll)), old)
        }
        XCTAssertEqual(try Data(contentsOf: conflict), Data("custom".utf8))
        try fm.removeItem(at: conflict)
        XCTAssertEqual(try prepare(["-windowed"]), ["-dx11", "-windowed"])
        XCTAssertEqual(try prepare(["-D3D11"]), ["-D3D11"])
        for dll in newDLLs {
            let file = target.appendingPathComponent(dll)
            XCTAssertEqual(try Data(contentsOf: file), new)
            try fm.removeItem(at: file)
        }
        XCTAssertEqual(try prepare([]), ["-dx11"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.path).sorted(),
                       ["Kena-Win64-Shipping.exe"] + newDLLs)
        let custom = target.appendingPathComponent("d3d11.dll")
        try Data("custom".utf8).write(to: custom)
        XCTAssertThrowsError(try prepare([]))
        XCTAssertEqual(try Data(contentsOf: custom), Data("custom".utf8))
        XCTAssertFalse(fm.fileExists(atPath: steam.appendingPathComponent("d3d11.dll").path))
    }

    func testBootstrapProgressAndPartialLibrary() throws {
        let prefix = try temporary()
        let steam = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        let apps = steam.appendingPathComponent("steamapps")
        let log = steam.appendingPathComponent("logs/bootstrap_log.txt")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: steam.appendingPathComponent("Steam.exe"))
        XCTAssertNil(Steam.updateProgress(prefix: prefix))
        let entry = "[2026-12-31 23:08:04] Downloading update (1,512 of 3,024 KB)...\r\n"
        try Data(String(repeating: entry, count: 100).utf8).write(to: log)
        XCTAssertEqual(Steam.updateProgress(prefix: prefix), 0.5)
        try Data((entry + "Extracting package...\r\n").utf8).write(to: log)
        XCTAssertNil(Steam.updateProgress(prefix: prefix))
        let manifest = #""AppState" { "appid" "7" "name" "测试游戏" }"#
        try Data(manifest.utf8).write(to: apps.appendingPathComponent("appmanifest_7.acf"))
        try Data([0xff, 0xfe]).write(to: apps.appendingPathComponent("appmanifest_8.acf"))
        XCTAssertEqual(try Steam.games(prefix: prefix).map(\.name), ["测试游戏"])
        XCTAssertNil(Steam.parseManifest(manifest + " } {", expected: 7))
        XCTAssertNil(Steam.parseManifest(manifest.replacingOccurrences(of: "测试", with: "\u{1b}"), expected: 7))
    }
}
