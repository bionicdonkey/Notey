import CryptoKit
import Foundation

public let sessionVersion = 1
public let maxClosedTabs = 20

public struct CursorPosition: Codable, Equatable, Sendable {
    public var line: Int
    public var column: Int
    public init(line: Int = 0, column: Int = 0) {
        self.line = line
        self.column = column
    }
}

public struct SelectionRange: Codable, Equatable, Sendable {
    public var start: CursorPosition
    public var end: CursorPosition
    public init(start: CursorPosition, end: CursorPosition) {
        self.start = start
        self.end = end
    }
}

/// What the file on disk looked like when the buffer was last in sync with it.
public struct DiskState: Codable, Equatable, Sendable {
    public var mtimeNs: Int64
    public var size: UInt64
    public var sha256: String
    public init(mtimeNs: Int64, size: UInt64, sha256: String) {
        self.mtimeNs = mtimeNs
        self.size = size
        self.sha256 = sha256
    }
}

public struct TabRecord: Codable, Equatable, Sendable {
    public var id: String
    /// Nil for an untitled tab.
    public var path: String?
    public var title: String
    public var pinned = false
    public var dirty = false
    /// File name inside `buffers/` holding the unsaved text.
    public var bufferFile: String?
    public var base: DiskState?
    public var encoding = "UTF-8"
    public var bom = false
    public var lineEnding: LineEnding = .lf
    /// Nil is automatic detection.
    public var language: String?
    public var cursor = CursorPosition()
    /// Top visible line (pixels mean nothing before layout and shift with zoom).
    public var scrollLine = 0
    public var selection: SelectionRange?

    public init(untitled title: String) {
        self.id = UUID().uuidString.lowercased()
        self.title = title
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        title = try c.decode(String.self, forKey: .title)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        dirty = try c.decodeIfPresent(Bool.self, forKey: .dirty) ?? false
        bufferFile = try c.decodeIfPresent(String.self, forKey: .bufferFile)
        base = try c.decodeIfPresent(DiskState.self, forKey: .base)
        encoding = try c.decode(String.self, forKey: .encoding)
        bom = try c.decodeIfPresent(Bool.self, forKey: .bom) ?? false
        lineEnding = try c.decode(LineEnding.self, forKey: .lineEnding)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        cursor = try c.decodeIfPresent(CursorPosition.self, forKey: .cursor) ?? CursorPosition()
        scrollLine = try c.decodeIfPresent(Int.self, forKey: .scrollLine) ?? 0
        selection = try c.decodeIfPresent(SelectionRange.self, forKey: .selection)
    }

    enum Keys: String, CodingKey {
        case id, path, title, pinned, dirty, bufferFile = "buffer_file", base, encoding, bom
        case lineEnding = "line_ending", language, cursor, scrollLine = "scroll_line", selection
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(path, forKey: .path)
        try c.encode(title, forKey: .title)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(dirty, forKey: .dirty)
        try c.encode(bufferFile, forKey: .bufferFile)
        try c.encode(base, forKey: .base)
        try c.encode(encoding, forKey: .encoding)
        try c.encode(bom, forKey: .bom)
        try c.encode(lineEnding, forKey: .lineEnding)
        try c.encode(language, forKey: .language)
        try c.encode(cursor, forKey: .cursor)
        try c.encode(scrollLine, forKey: .scrollLine)
        try c.encode(selection, forKey: .selection)
    }

    /// Untitled tabs with text and dirty file tabs need their text stored; clean file tabs are re-read.
    public func needsBuffer(hasText: Bool) -> Bool { path == nil ? hasText : dirty }

    public static func bufferFileName(for id: String) -> String { "\(id).txt" }
}

public enum SessionParseError: Error, Equatable {
    case invalid(String)
    /// Written by a newer Notey. Read-only best effort; never overwrite.
    case tooNew(Int)
}

public struct Session: Codable, Equatable, Sendable {
    public var version = sessionVersion
    /// Seconds since the Unix epoch.
    public var savedAt: Int64 = 0
    public var activeTab: String?
    public var tabs: [TabRecord] = []
    public var closedTabs: [TabRecord] = []

    public init() {}

    enum Keys: String, CodingKey { case version, savedAt = "saved_at", activeTab = "active_tab", tabs, closedTabs = "closed_tabs" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        version = try c.decode(Int.self, forKey: .version)
        savedAt = try c.decodeIfPresent(Int64.self, forKey: .savedAt) ?? 0
        activeTab = try c.decodeIfPresent(String.self, forKey: .activeTab)
        tabs = try c.decode([TabRecord].self, forKey: .tabs)
        closedTabs = try c.decodeIfPresent([TabRecord].self, forKey: .closedTabs) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(version, forKey: .version)
        try c.encode(savedAt, forKey: .savedAt)
        try c.encode(activeTab, forKey: .activeTab)
        try c.encode(tabs, forKey: .tabs)
        try c.encode(closedTabs, forKey: .closedTabs)
    }

    public static func parse(_ json: Data) throws -> Session {
        // Peek at the version first: a newer file may not match our shape at all.
        guard let any = try? JSONSerialization.jsonObject(with: json), let obj = any as? [String: Any] else {
            throw SessionParseError.invalid("not a JSON object")
        }
        let version = (obj["version"] as? Int) ?? 0
        if version > sessionVersion { throw SessionParseError.tooNew(version) }
        do { return try JSONDecoder().decode(Session.self, from: json) } catch { throw SessionParseError.invalid("\(error)") }
    }

    public func toJSON() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }

    /// Pushes a closed tab, newest first, bounded.
    public mutating func rememberClosed(_ tab: TabRecord) {
        closedTabs.insert(tab, at: 0)
        if closedTabs.count > maxClosedTabs { closedTabs.removeLast(closedTabs.count - maxClosedTabs) }
    }

    /// Buffer files the manifest refers to.
    public var referencedBuffers: Set<String> {
        Set((tabs + closedTabs).compactMap(\.bufferFile))
    }
}

public enum Reconcile: Equatable, Sendable {
    /// Disk matches what the snapshot was based on.
    case inSync
    /// Disk changed since the snapshot: keep the user's buffer and offer Reload / Keep mine.
    case diskChanged
    /// The file is gone.
    case missing
}

public enum SessionTools {
    public static func sha256Hex(_ bytes: [UInt8]) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// Same size and either the same mtime or the same content: touching a file without changing
    /// it does not count as a change.
    public static func reconcile(base: DiskState?, disk: DiskState?) -> Reconcile {
        guard let d = disk else { return .missing }
        guard let b = base else { return .diskChanged }
        return b.size == d.size && (b.mtimeNs == d.mtimeNs || b.sha256 == d.sha256) ? .inSync : .diskChanged
    }
}
