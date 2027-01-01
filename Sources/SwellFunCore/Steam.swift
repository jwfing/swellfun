import Foundation

public enum Steam {
    public static func executable(prefix: URL) throws -> URL {
        let options = ["drive_c/Program Files (x86)/Steam/steam.exe", "drive_c/Program Files/Steam/steam.exe"]
        for p in options {
            let url = prefix.appendingPathComponent(p)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        throw Failure("Steam not installed at its default location. Run steam install first.")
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
                let text = try String(contentsOf: url, encoding: .utf8)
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
        guard !quoted, tokens.first == "s:AppState" else { return nil }
        var depth = 0
        var index = 1
        var fields: [String: String] = [:]
        while index < tokens.count {
            let token = tokens[index]
            if token == "{" { depth += 1 }
            else if token == "}" { depth -= 1 }
            else if depth == 1, index + 1 < tokens.count, tokens[index + 1].hasPrefix("s:") {
                fields[String(token.dropFirst(2)).lowercased()] = String(tokens[index + 1].dropFirst(2))
                index += 1
            }
            index += 1
        }
        guard depth == 0, let value = fields["appid"], UInt32(value) == expected,
              let name = fields["name"], !name.isEmpty else { return nil }
        // A manifest can exist while a game is downloading or updating.
        // The CLI calls these "local manifests", not verified playable games.
        return SteamGame(appID: expected, name: name)
    }
}
