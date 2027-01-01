import Foundation

/// Decide which setup steps are safe to resume without changing an existing bottle.
public struct Setup {
    public let store: Store
    public let id: String
    public let runtimeID: String
    public let bin: URL

    public init(store: Store, id: String, runtimeID: String, engine: URL) throws {
        try validateID(id)
        try validateID(runtimeID)
        self.store = store
        self.id = id
        self.runtimeID = runtimeID
        self.bin = try RuntimeSupport.discoverBin(engine)
    }

    public enum Step: Equatable {
        case register, initialize, install, ready
    }

    public func nextStep() throws -> Step {
        let fm = FileManager.default
        try store.prepare()
        let exists = fm.fileExists(atPath: try store.bottleDir(id).path)
        if exists {
            guard fm.fileExists(atPath: try store.bottleDir(id).appendingPathComponent("bottle.json").path) else {
                throw Failure("Unfinished bottle \(id). Inspect \(try store.log(id).path) and choose a new --bottle ID.")
            }
            let bottle = try store.bottle(id)
            guard bottle.runtime == runtimeID, bottle.backend == .wined3d else {
                throw Failure("Bottle \(id) uses a different runtime or backend. Choose a new --bottle ID.")
            }
            try RuntimeSupport.checkPrefix(store.prefix(id))
        }
        if !exists && !fm.fileExists(atPath: store.runtimes.appendingPathComponent(runtimeID + ".json").path) {
            return .register
        }
        let runtime = try store.runtime(runtimeID)
        guard runtime.bin.resolvingSymlinksInPath().path == bin.resolvingSymlinksInPath().path else {
            throw Failure("Runtime \(runtimeID) points to another engine. Choose a new --runtime ID.")
        }
        guard exists else { return .initialize }
        let prefix = try store.prefix(id)
        return (try? Steam.executable(prefix: prefix)) == nil ? .install : .ready
    }
}
