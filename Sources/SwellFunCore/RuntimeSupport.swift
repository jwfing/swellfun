import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum RuntimeSupport {
    public static func discoverBin(_ root: URL) throws -> URL {
        let fm = FileManager.default
        let candidates = ["", "bin", "Wine/bin", "Libraries/Wine/bin", "Contents/Resources/wine/bin",
                          "Contents/SharedSupport/wine/bin", "Contents/Resources/bin"]
        for suffix in candidates {
            let dir = suffix.isEmpty ? root : root.appendingPathComponent(suffix, isDirectory: true)
            if ["wine", "wineserver"].allSatisfy({ fm.isExecutableFile(atPath: dir.appendingPathComponent($0).path) }) {
                return dir.standardizedFileURL
            }
        }
        throw Failure("No executable wine and wineserver pair found. Pass the exact Wine bin directory.")
    }

    public static func environment(runtime: Runtime, prefix: URL?, backend: Backend = .wined3d,
                                   base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base.filter { !$0.key.hasPrefix("WINE") && !$0.key.hasPrefix("DXVK_") && !$0.key.hasPrefix("DXMT_") }
        env["PATH"] = runtime.bin.path + ":" + (base["PATH"] ?? "/usr/bin:/bin")
        env["WINESERVER"] = runtime.wineserver.path
        env["WINELOADER"] = runtime.wine.path
        env["WINEDEBUG"] = base["SWELLFUN_WINEDEBUG"] ?? "-all"
        if let prefix = prefix { env["WINEPREFIX"] = prefix.path }
        if !backend.overrides.isEmpty { env["WINEDLLOVERRIDES"] = backend.overrides }
        return env
    }

    public static func capture(_ executable: URL, args: [String], environment: [String: String]? = nil) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw Failure("Process failed (" + String(process.terminationStatus) + "): " + text)
        }
        return text
    }

    // No shell interpolation. The Wine executable and its matching wineserver
    // are always taken from the registered runtime.
    public static func run(_ executable: URL, args: [String], environment: [String: String], log: URL,
                           cwd: URL? = nil) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: log.path) {
            guard fm.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw Failure("Could not create log: " + log.path)
            }
        }
        let fd = open(log.path, O_WRONLY | O_APPEND | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure("Could not open log for append: " + log.path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let timestamp = ISO8601DateFormatter().string(from: Date())
        try handle.write(contentsOf: Data(("\n[" + timestamp + "] " + executable.lastPathComponent + "\n").utf8))
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.environment = environment
        process.currentDirectoryURL = cwd
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        process.waitUntilExit()
        let status = process.terminationStatus
        try handle.write(contentsOf: Data(("[" + timestamp + "] exit " + String(status) + "\n").utf8))
        guard status == 0 else { throw Failure("Wine process exited with status " + String(status) + ". See " + log.path) }
    }
}
