import Foundation

public enum Graphics {
    // A backend directory must contain x64 and x32 (or x86) PE DLLs for
    // the exact macOS Wine runtime. Do not install Linux DXVK blindly.
    public static func files(backend: Backend, source: URL) throws -> [(URL, String)] {
        if backend == .wined3d { return [] }
        let fm = FileManager.default
        var result: [(URL, String)] = []
        for (choices, dest) in [(["x64"], "system32"), (["x32", "x86"], "syswow64")] {
            for dll in backend.dlls {
                let urls = choices.map { source.appendingPathComponent($0).appendingPathComponent(dll + ".dll") }
                guard let match = urls.first(where: { fm.fileExists(atPath: $0.path) }) else {
                    throw Failure("Missing " + dll + ".dll for " + dest + " in " + source.path)
                }
                let expectedMachine: UInt16 = dest == "system32" ? 0x8664 : 0x014c
                guard try peMachine(match) == expectedMachine else {
                    throw Failure("Wrong Windows DLL architecture: " + match.path)
                }
                result.append((match, dest + "/" + dll + ".dll"))
            }
        }
        return result
    }

    public static func peMachine(_ file: URL) throws -> UInt16 {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count >= 64, data[0] == 0x4d, data[1] == 0x5a else { throw Failure("Not a PE file: " + file.path) }
        let offset = Int(data[60]) | (Int(data[61]) << 8) | (Int(data[62]) << 16) | (Int(data[63]) << 24)
        guard offset <= data.count - 6, data[offset] == 0x50, data[offset+1] == 0x45,
              data[offset+2] == 0, data[offset+3] == 0 else { throw Failure("Invalid PE header: " + file.path) }
        return UInt16(data[offset+4]) | (UInt16(data[offset+5]) << 8)
    }

    public static func stage(backend: Backend, runtime: Runtime, prefix: URL) throws {
        guard backend != .wined3d else { return }
        guard let path = runtime.graphicsPath(backend) else {
            throw Failure("No compatible " + backend.rawValue + " DLL directory registered for this runtime.")
        }
        let files = try files(backend: backend, source: URL(fileURLWithPath: path))
        let fm = FileManager.default
        let windows = prefix.appendingPathComponent("drive_c/windows", isDirectory: true)
        for (source, relative) in files {
            let dest = windows.appendingPathComponent(relative)
            guard dest.deletingLastPathComponent().resolvingSymlinksInPath().path
                .hasPrefix(prefix.resolvingSymlinksInPath().path + "/") else {
                throw Failure("Refusing to write outside the bottle: " + dest.path)
            }
            // Remove the directory entry, never overwrite through a symlink
            // to a shared runtime. The prefix is newly initialized only.
            if fm.fileExists(atPath: dest.path) || (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: source.resolvingSymlinksInPath(), to: dest)
        }
    }
}
