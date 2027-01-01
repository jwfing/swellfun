import Foundation

public struct Failure: Error, CustomStringConvertible {
    public let description: String
    public init(_ message: String) { description = message }
}

public enum Backend: String, Codable, CaseIterable {
    case wined3d, dxmt, dxvk
    public var dlls: [String] {
        switch self {
        case .wined3d: return []
        case .dxmt: return ["d3d10core", "d3d11", "dxgi"]
        case .dxvk: return ["d3d9", "d3d10core", "d3d11", "dxgi"]
        }
    }
    public var overrides: String {
        dlls.isEmpty ? "" : dlls.joined(separator: ",") + "=n,b"
    }
}

public struct Runtime: Codable {
    public let id: String
    public let binPath: String
    public let version: String
    public let dxmtPath: String?
    public let dxvkPath: String?
    public init(id: String, binPath: String, version: String, dxmtPath: String? = nil, dxvkPath: String? = nil) {
        self.id = id
        self.binPath = binPath
        self.version = version
        self.dxmtPath = dxmtPath
        self.dxvkPath = dxvkPath
    }
    public var bin: URL { URL(fileURLWithPath: binPath, isDirectory: true) }
    public var wine: URL { bin.appendingPathComponent("wine") }
    public var wineserver: URL { bin.appendingPathComponent("wineserver") }
    public func graphicsPath(_ backend: Backend) -> String? {
        switch backend {
        case .wined3d: return nil
        case .dxmt: return dxmtPath
        case .dxvk: return dxvkPath
        }
    }
}

public struct Bottle: Codable {
    public let id: String
    public let runtime: String
    public let backend: Backend
    public let createdAt: Date
    public init(id: String, runtime: String, backend: Backend, createdAt: Date = Date()) {
        self.id = id
        self.runtime = runtime
        self.backend = backend
        self.createdAt = createdAt
    }
}

public struct SteamGame: Equatable {
    public let appID: UInt32
    public let name: String
}

public func validateID(_ id: String) throws {
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
    guard !id.isEmpty, id.count <= 64, id.unicodeScalars.allSatisfy({ allowed.contains($0) }),
          let first = id.first, first.isLetter || first.isNumber else {
        throw Failure("Invalid identifier: use 1–64 lowercase ASCII letters, digits, '-' or '_', starting with a letter or digit.")
    }
}

public func parseAppID(_ text: String) throws -> UInt32 {
    guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
          let value = UInt32(text), value > 0 else { throw Failure("Invalid Steam App ID.") }
    return value
}
