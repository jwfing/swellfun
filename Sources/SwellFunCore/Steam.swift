import Foundation

public enum Steam {
    public static func executable(prefix: URL) throws -> URL {
        for folder in ["Program Files (x86)", "Program Files"] {
            let directory = prefix.appendingPathComponent("drive_c/\(folder)/Steam")
            for name in ["Steam.exe", "steam.exe"] {
                let url = directory.appendingPathComponent(name)
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    return url
                }
            }
        }
        throw Failure("Steam not installed at its default location. Run steam install first.")
    }

    /// The Windows bootstrapper exits with 42 when handing off to an updated
    /// Steam process. Only accept that status with evidence from this launch.
    public struct UpdateLog {
        private let log: URL
        private let offset: UInt64

        public init?(prefix: URL) {
            guard let exe = try? Steam.executable(prefix: prefix) else { return nil }
            log = exe.deletingLastPathComponent().appendingPathComponent("logs/bootstrap_log.txt")
            let attributes = try? FileManager.default.attributesOfItem(atPath: log.path)
            offset = (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
        }

        public func didRelaunch() -> Bool {
            guard let handle = try? FileHandle(forReadingFrom: log) else { return false }
            defer { try? handle.close() }
            guard let end = try? handle.seekToEnd(), end > offset,
                  (try? handle.seek(toOffset: max(offset, end > 65536 ? end - 65536 : 0))) != nil,
                  let data = try? handle.read(upToCount: 65536) else { return false }
            return String(decoding: data, as: UTF8.self).contains("Update complete, launching Steam")
        }
    }

    /// Read just the tail of the Windows bootstrap log. Return nil once the
    /// updater moves on, or if the log format differs from the known format.
    public static func updateProgress(prefix: URL) -> Double? {
        guard let exe = try? executable(prefix: prefix) else { return nil }
        let log = exe.deletingLastPathComponent().appendingPathComponent("logs/bootstrap_log.txt")
        guard let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)) != nil,
              let data = try? handle.read(upToCount: 4096),
              let last = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).last,
              let range = last.range(of: "Downloading update (") else { return nil }
        let numbers = last[range.upperBound...].replacingOccurrences(of: ",", with: "")
            .components(separatedBy: " of ")
        guard numbers.count == 2, let done = UInt64(numbers[0]),
              let total = UInt64(numbers[1].prefix(while: \.isNumber)), total > 0, done <= total else { return nil }
        return Double(done) / Double(total)
    }

    // Read the default Steam library only in MVP. No account/API scraping.
    public static func games(prefix: URL) throws -> [SteamGame] {
        let dir = try executable(prefix: prefix).deletingLastPathComponent().appendingPathComponent("steamapps")
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return [] }
        return try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("appmanifest_") && $0.pathExtension == "acf" }
            .compactMap { url in
                let filenameID = String(url.deletingPathExtension().lastPathComponent.dropFirst("appmanifest_".count))
                guard let id = try? parseAppID(filenameID) else { return nil }
                // Steam may be replacing a manifest while the library is refreshed.
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return parseManifest(text, expected: id)
            }.sorted { $0.appID < $1.appID }
    }

    public static func parseManifest(_ text: String, expected: UInt32) -> SteamGame? {
        // Steam ACF values are quoted. Handle escaped quotes/backslashes,
        // and only the top-level AppState fields (not nested depots).
        var tokens: [String] = []
        var buffer = ""
        var quoted = false
        var escaped = false
        for ch in text {
            if quoted {
                if escaped { buffer.append(ch); escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { tokens.append("s:" + buffer); buffer = ""; quoted = false }
                else { buffer.append(ch) }
            } else if ch == "\"" { quoted = true }
            else if ch == "{" || ch == "}" { tokens.append(String(ch)) }
        }
        guard !quoted, tokens.starts(with: ["s:AppState", "{"]), tokens.last == "}" else { return nil }
        var depth = 0
        var index = 1
        var fields: [String: String] = [:]
        while index < tokens.count {
            let token = tokens[index]
            if token == "{" { depth += 1 }
            else if token == "}" {
                depth -= 1
                if depth < 0 || (depth == 0 && index != tokens.count - 1) { return nil }
            }
            else if depth == 1, index + 1 < tokens.count, tokens[index + 1].hasPrefix("s:") {
                fields[String(token.dropFirst(2)).lowercased()] = String(tokens[index + 1].dropFirst(2))
                index += 1
            }
            index += 1
        }
        guard depth == 0, let value = fields["appid"], (try? parseAppID(value)) == expected,
              let name = fields["name"], !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        // A manifest can exist while a game is downloading or updating.
        // The CLI calls these "local manifests", not verified playable games.
        return SteamGame(appID: expected, name: name)
    }
}
