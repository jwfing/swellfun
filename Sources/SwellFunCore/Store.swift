import Foundation

public struct Store {
    public let root: URL
    private let fm = FileManager.default

    public init(root: URL) { self.root = root.standardizedFileURL }

    public static func defaultRoot() -> URL {
        if let custom = ProcessInfo.processInfo.environment["SWELLFUN_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SwellFun", isDirectory: true)
    }

    public var runtimes: URL { root.appendingPathComponent("runtimes", isDirectory: true) }
    public var bottles: URL { root.appendingPathComponent("bottles", isDirectory: true) }
    public var logs: URL { root.appendingPathComponent("logs", isDirectory: true) }

    public func prepare() throws {
        for dir in [root, runtimes, bottles, logs] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    public func bottleDir(_ id: String) throws -> URL {
        try validateID(id)
        return bottles.appendingPathComponent(id, isDirectory: true)
    }
    public func prefix(_ id: String) throws -> URL {
        try bottleDir(id).appendingPathComponent("prefix", isDirectory: true)
    }
    public func log(_ id: String) throws -> URL {
        try validateID(id)
        return logs.appendingPathComponent(id + ".log")
    }
    private func runtimeFile(_ id: String) throws -> URL {
        try validateID(id)
        return runtimes.appendingPathComponent(id + ".json")
    }
    private func bottleFile(_ id: String) throws -> URL {
        try bottleDir(id).appendingPathComponent("bottle.json")
    }

    private func save<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url, options: [.atomic])
    }
    private func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(contentsOf: url))
    }

    public func addRuntime(_ runtime: Runtime) throws {
        try prepare()
        let file = try runtimeFile(runtime.id)
        guard !fm.fileExists(atPath: file.path) else { throw Failure("Runtime already registered: " + runtime.id) }
        try save(runtime, to: file)
    }
    public func runtime(_ id: String) throws -> Runtime {
        let file = try runtimeFile(id)
        guard fm.fileExists(atPath: file.path) else { throw Failure("Runtime not registered: " + id) }
        let value = try load(Runtime.self, from: file)
        guard value.id == id else { throw Failure("Runtime metadata ID mismatch.") }
        return value
    }
    public func listRuntimes() throws -> [Runtime] {
        try prepare()
        return try fm.contentsOfDirectory(atPath: runtimes.path)
            .filter { $0.hasSuffix(".json") }.sorted()
            .map { try runtime(String($0.dropLast(5))) }
    }

    // Reserve the name before invoking Wine. A failed init leaves its directory
    // for diagnosis and never overwrites a previously created prefix.
    public func reserveBottle(_ id: String) throws {
        try prepare()
        let dir = try bottleDir(id)
        guard !fm.fileExists(atPath: dir.path) else {
            throw Failure("Bottle directory already exists; choose another name or inspect it: " + dir.path)
        }
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    public func finishBottle(_ bottle: Bottle) throws {
        try save(bottle, to: bottleFile(bottle.id))
    }

    public func bottle(_ id: String) throws -> Bottle {
        let file = try bottleFile(id)
        guard fm.fileExists(atPath: file.path) else { throw Failure("Bottle not initialized: " + id) }
        let value = try load(Bottle.self, from: file)
        guard value.id == id else { throw Failure("Bottle metadata ID mismatch.") }
        return value
    }

    private var selection: URL { root.appendingPathComponent("steam-bottle.json") }

    public func steamBottleID() throws -> String {
        guard fm.fileExists(atPath: selection.path) else { return "steam" }
        let id = try load(String.self, from: selection)
        try validateID(id)
        return id
    }

    public func selectSteamBottle(_ id: String) throws {
        _ = try bottle(id)
        let prefix = try prefix(id)
        try RuntimeSupport.checkPrefix(prefix)
        _ = try Steam.executable(prefix: prefix)
        try save(id, to: selection)
    }

    public func listBottles() throws -> [Bottle] {
        try prepare()
        return try fm.contentsOfDirectory(atPath: bottles.path).sorted().compactMap { id in
            guard (try? validateID(id)) != nil else { return nil }
            let file = try bottleFile(id)
            return fm.fileExists(atPath: file.path) ? try bottle(id) : nil
        }
    }
}
