import Foundation

public enum SessionSource: Equatable, Sendable {
    case fresh
    case manifest
    /// The manifest was unreadable; the previous one was used.
    case backup
    /// Both were unreadable; they were moved aside and we start empty.
    case quarantined(String)
    /// Written by a newer Notey. Loaded read-only and never overwritten.
    case newer(Int)
}

/// Crash-safe storage for the session manifest and per-tab buffer files.
public final class SessionStore {
    static let manifestName = "session.json"
    static let backupName = "session.json.bak"
    static let buffersName = "buffers"

    public let dir: String
    /// Set when the on-disk session came from a newer version.
    private var frozen = false

    public init(dir: String) { self.dir = dir }

    /// `NOTEY_SESSION_DIR`, else `~/Library/Application Support/Notey/session`.
    public static func defaultDir() -> String {
        if let d = ProcessInfo.processInfo.environment["NOTEY_SESSION_DIR"], !d.isEmpty { return d }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Notey/session").path
    }

    private var buffersDir: String { (dir as NSString).appendingPathComponent(Self.buffersName) }
    private func path(_ name: String) -> String { (dir as NSString).appendingPathComponent(name) }

    static func privateDir(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(path, 0o700)
    }

    private func parse(_ path: String) -> Result<Session, SessionParseError> {
        guard let data = FileManager.default.contents(atPath: path) else { return .failure(.invalid("unreadable")) }
        do { return .success(try Session.parse(data)) } catch { return .failure(error as? SessionParseError ?? .invalid("\(error)")) }
    }

    public func load() -> (session: Session, source: SessionSource) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: path(Self.manifestName)) && !fm.fileExists(atPath: path(Self.backupName)) {
            return (Session(), .fresh)
        }
        switch parse(path(Self.manifestName)) {
        case .success(let s): return (s, .manifest)
        case .failure(.tooNew(let v)):
            frozen = true
            return (Session(), .newer(v))
        case .failure(.invalid): break
        }
        if case .success(let s) = parse(path(Self.backupName)) { return (s, .backup) }
        return (Session(), .quarantined(quarantine()))
    }

    /// Moves unreadable manifests (not the buffer files, which may still hold text) aside.
    private func quarantine() -> String {
        let aside = path("corrupt-\(Int(Date().timeIntervalSince1970))")
        try? Self.privateDir(aside)
        for name in [Self.manifestName, Self.backupName] where FileManager.default.fileExists(atPath: path(name)) {
            try? FileManager.default.moveItem(atPath: path(name), toPath: (aside as NSString).appendingPathComponent(name))
        }
        return aside
    }

    /// Writes the manifest, keeping the previous one as `session.json.bak`.
    public func saveManifest(_ session: Session) throws {
        if frozen { return }
        try Self.privateDir(dir)
        let fm = FileManager.default
        if fm.fileExists(atPath: path(Self.manifestName)) {
            // A copy, not a move: the manifest must exist at every instant.
            try? fm.removeItem(atPath: path(Self.backupName))
            try fm.copyItem(atPath: path(Self.manifestName), toPath: path(Self.backupName))
        }
        try FileIO.atomicWrite(path(Self.manifestName), [UInt8](session.toJSON()), mode: 0o600)
    }

    public func writeBuffer(_ file: String, text: String) throws {
        if frozen { return }
        try Self.privateDir(buffersDir)
        try FileIO.atomicWrite((buffersDir as NSString).appendingPathComponent(file), Array(text.utf8), mode: 0o600)
    }

    public func readBuffer(_ file: String) throws -> String {
        // Names come from the manifest; refuse anything that is not a plain file name.
        guard !file.isEmpty, !file.contains("/"), !file.contains("..") else {
            throw POSIXError(.EINVAL)
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: (buffersDir as NSString).appendingPathComponent(file)))
        guard let s = String(data: data, encoding: .utf8) else { throw POSIXError(.EILSEQ) }
        return s
    }

    public func removeBuffer(_ file: String) {
        guard !file.contains("/"), !file.contains("..") else { return }
        try? FileManager.default.removeItem(atPath: (buffersDir as NSString).appendingPathComponent(file))
    }

    /// Deletes buffer files the session no longer refers to (and leftover temp files). Returns how many.
    @discardableResult
    public func removeOrphans(_ session: Session) -> Int {
        if frozen { return 0 }
        let keep = session.referencedBuffers
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: buffersDir) else { return 0 }
        var removed = 0
        for n in names where !keep.contains(n) {
            if (try? FileManager.default.removeItem(atPath: (buffersDir as NSString).appendingPathComponent(n))) != nil { removed += 1 }
        }
        return removed
    }

    /// Forget everything ("Remember tabs" off, or "Clear saved session").
    public func clear() {
        if frozen { return }
        let fm = FileManager.default
        try? fm.removeItem(atPath: buffersDir)
        try? fm.removeItem(atPath: path(Self.manifestName))
        try? fm.removeItem(atPath: path(Self.backupName))
    }

    /// Loads the text of every tab that has a buffer file, keyed by tab id. A missing or unreadable
    /// file is simply absent, so one bad tab never blocks the others.
    public func readAllBuffers(_ session: Session) -> [String: String] {
        var out = [String: String]()
        for t in session.tabs + session.closedTabs {
            if let f = t.bufferFile, let text = try? readBuffer(f) { out[t.id] = text }
        }
        return out
    }
}
