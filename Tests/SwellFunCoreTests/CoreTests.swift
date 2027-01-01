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
}
