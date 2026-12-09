import Foundation

/// A banner shown above a tab's text (spec §3.10, §5.6, §9.2, §9.6).
public enum DocumentBanner: Equatable, Sendable {
    /// The file changed on disk while the tab has unsaved edits: Reload / Keep mine.
    case changedOnDisk
    /// The file was deleted or moved: Save As… / Close.
    case deletedOnDisk
    /// A restored tab's file no longer exists.
    case missingOnRestore
    /// Opened as a guessed encoding: Reopen with encoding….
    case guessedEncoding(String)
    /// Some bytes were not valid in the encoding and were replaced.
    case invalidBytes
    /// The session could not be written.
    case sessionNotSaved
}

/// One tab. The model owns the facts; the editor view owns the live text and hands it back
/// through `textProvider` when a snapshot is needed.
public final class Document {
    public var record: TabRecord
    public var disk: DiskState?
    public var readOnly = false
    public var banner: DocumentBanner?
    public var largeFile = false
    /// Text before a view exists (a restored tab, a freshly opened file).
    public var initialText = ""
    /// Set by the editor: the live text, `\n`-normalised.
    public var textProvider: (() -> String)?
    /// Set by the editor: refresh cursor, selection and scroll position into `record`.
    public var refresh: (() -> Void)?
    /// Set by the editor: the text length in UTF-16 units, without copying the text.
    public var textLengthProvider: (() -> Int)?

    public var id: String { record.id }
    public var path: String? { record.path }
    public var isUntitled: Bool { record.path == nil }
    public var isDirty: Bool { get { record.dirty } set { record.dirty = newValue } }
    public var text: String { textProvider?() ?? initialText }
    public var hasText: Bool { (textLengthProvider?() ?? initialText.utf16.count) > 0 }

    public init(record: TabRecord) { self.record = record }

    public var encoding: TextEncoding {
        get { TextEncoding(name: record.encoding) ?? .utf8 }
        set { record.encoding = newValue.name }
    }
}

/// A closed tab kept for "Reopen closed tab", with its unsaved text.
public struct ClosedTab: Equatable, Sendable {
    public var record: TabRecord
    public var text: String?
}

public struct SessionSnapshot {
    public var session: Session
    /// Buffer file name to text, for the tabs that need one.
    public var buffers: [String: String]
}

/// The open tabs and what happens to them: opening without duplicates, closing, reopening,
/// pinning, titles, and turning all of it into a session and back. No UI in here.
public final class Workspace {
    public private(set) var documents: [Document] = []
    public var activeID: String?
    public private(set) var closed: [ClosedTab] = []
    public var recent = RecentList(max: 15)
    var untitledNumbers: [String: Int] = [:]

    public init() {}

    public var active: Document? { documents.first { $0.id == activeID } }
    public var activeIndex: Int? { documents.firstIndex { $0.id == activeID } }

    // MARK: opening

    @discardableResult
    public func newUntitled() -> Document {
        let used = Set(untitledNumbers.values)
        var n = 1
        while used.contains(n) { n += 1 }
        let d = Document(record: TabRecord(untitled: n == 1 ? "Untitled" : "Untitled \(n)"))
        untitledNumbers[d.id] = n
        documents.append(d)
        activeID = d.id
        return d
    }

    static func canonical(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }

    public func document(forPath path: String) -> Document? {
        let c = Self.canonical(path)
        return documents.first { $0.path.map(Self.canonical) == c }
    }

    /// Adds a tab for an already-read file. An untouched, empty, untitled active tab is replaced
    /// (spec §3.2); a file that is already open just activates its tab.
    @discardableResult
    public func add(file path: String, loaded: LoadedFile) -> (doc: Document, existing: Bool) {
        if let d = document(forPath: path) {
            activeID = d.id
            return (d, true)
        }
        var rec = TabRecord(untitled: (path as NSString).lastPathComponent)
        rec.path = Self.canonical(path)
        rec.encoding = loaded.decoded.encoding.name
        rec.bom = loaded.decoded.bom
        rec.lineEnding = loaded.decoded.lineEnding
        rec.base = loaded.disk
        let d = Document(record: rec)
        d.initialText = loaded.decoded.text
        d.disk = loaded.disk
        d.readOnly = loaded.readOnly
        if loaded.decoded.hadErrors {
            d.banner = .invalidBytes
        } else if loaded.decoded.confidence == .guessed {
            d.banner = .guessedEncoding(loaded.decoded.encoding.label)
        }
        if let a = active, a.isUntitled, !a.isDirty, !a.hasText {
            let i = documents.firstIndex { $0 === a }!
            untitledNumbers[a.id] = nil
            documents[i] = d
        } else {
            documents.append(d)
        }
        activeID = d.id
        recent.push(rec.path!)
        return (d, false)
    }

    /// A tab was saved to (or moved to) `path`: it is no longer an untitled tab.
    public func didAssign(path: String, to d: Document) {
        let c = Self.canonical(path)
        d.record.path = c
        d.record.title = (c as NSString).lastPathComponent
        untitledNumbers[d.id] = nil
        recent.push(c)
    }

    // MARK: closing

    /// Closes a tab and remembers it. Closing the last tab leaves a fresh Untitled one.
    @discardableResult
    public func close(_ id: String) -> ClosedTab? {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return nil }
        let d = documents.remove(at: i)
        d.refresh?()
        var rec = d.record
        rec.bufferFile = nil
        let keepsText = rec.needsBuffer(hasText: d.hasText)
        let entry = ClosedTab(record: rec, text: keepsText ? d.text : nil)
        closed.insert(entry, at: 0)
        if closed.count > maxClosedTabs { closed.removeLast(closed.count - maxClosedTabs) }
        untitledNumbers[d.id] = nil
        if documents.isEmpty {
            newUntitled()
        } else if activeID == id {
            activeID = documents[min(i, documents.count - 1)].id
        }
        return entry
    }

    public func closeOthers(keeping id: String) {
        for d in documents where d.id != id && !d.record.pinned { close(d.id) }
    }

    public func closeToTheRight(of id: String) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        for d in documents[(i + 1)...] where !d.record.pinned { close(d.id) }
    }

    /// Brings back the most recently closed tab with its text.
    @discardableResult
    public func reopenClosed() -> Document? {
        guard !closed.isEmpty else { return nil }
        let c = closed.removeFirst()
        var rec = c.record
        rec.id = UUID().uuidString.lowercased()
        // An untouched empty Untitled tab makes way for it, as for a freshly opened file.
        let d = Document(record: rec)
        d.initialText = c.text ?? ""
        if rec.path == nil {
            let used = Set(untitledNumbers.values)
            var n = 1
            while used.contains(n) { n += 1 }
            d.record.title = n == 1 ? "Untitled" : "Untitled \(n)"
            untitledNumbers[d.id] = n
        }
        documents.append(d)
        activeID = d.id
        return d
    }

    // MARK: order and pinning

    /// Moves a tab; pinned tabs always stay left of unpinned ones.
    public func move(_ id: String, to index: Int) {
        guard let from = documents.firstIndex(where: { $0.id == id }) else { return }
        let d = documents.remove(at: from)
        let pinnedCount = documents.filter { $0.record.pinned }.count
        let lo = d.record.pinned ? 0 : pinnedCount
        let hi = d.record.pinned ? pinnedCount : documents.count
        documents.insert(d, at: min(max(index, lo), hi))
    }

    public func togglePin(_ id: String) {
        guard let d = documents.first(where: { $0.id == id }) else { return }
        d.record.pinned.toggle()
        let pinnedOthers = documents.filter { $0.record.pinned && $0 !== d }.count
        move(id, to: d.record.pinned ? pinnedOthers : Int.max)
    }

    /// Wraps around, as Ctrl+Tab does.
    public func activate(offset: Int) {
        guard let i = activeIndex, !documents.isEmpty else { return }
        activeID = documents[((i + offset) % documents.count + documents.count) % documents.count].id
    }

    /// Alt+1…9 (1-based).
    public func activate(number n: Int) {
        guard n >= 1, n <= documents.count else { return }
        activeID = documents[n - 1].id
    }

    // MARK: titles

    /// The tab title: the file name, plus the shortest parent-directory suffix that tells two
    /// tabs of the same name apart (`main.rs — src/ui`).
    public func displayTitle(_ d: Document) -> String {
        guard let path = d.path else { return d.record.title }
        let name = (path as NSString).lastPathComponent
        let same = documents.filter { $0 !== d && $0.path.map { ($0 as NSString).lastPathComponent } == name }
        guard !same.isEmpty else { return name }
        func parents(_ p: String) -> [String] { ((p as NSString).deletingLastPathComponent as NSString).pathComponents.filter { $0 != "/" } }
        let mine = parents(path)
        var depth = 1
        while depth < mine.count {
            let suffix = mine.suffix(depth)
            if same.allSatisfy({ parents($0.path!).suffix(depth) != suffix }) { break }
            depth += 1
        }
        let label = mine.suffix(depth).joined(separator: "/")
        return label.isEmpty ? name : "\(name) — \(label)"
    }

    // MARK: session

    /// With `includeText` false the open tabs' text is not copied (their buffer files are written
    /// separately, on edit); `buffers` then holds only the closed tabs'.
    public func snapshot(includeText: Bool = true, now: Date = Date()) -> SessionSnapshot {
        var s = Session()
        s.savedAt = Int64(now.timeIntervalSince1970)
        s.activeTab = activeID
        var buffers = [String: String]()
        for d in documents {
            d.refresh?()
            var rec = d.record
            if rec.needsBuffer(hasText: d.hasText) {
                rec.bufferFile = TabRecord.bufferFileName(for: rec.id)
                if includeText { buffers[rec.bufferFile!] = d.text }
            } else {
                rec.bufferFile = nil
            }
            s.tabs.append(rec)
        }
        for c in closed {
            var rec = c.record
            if let t = c.text {
                rec.bufferFile = TabRecord.bufferFileName(for: rec.id)
                buffers[rec.bufferFile!] = t
            } else {
                rec.bufferFile = nil
            }
            s.closedTabs.append(rec)
        }
        return SessionSnapshot(session: s, buffers: buffers)
    }

    /// Rebuilds the tabs from a stored session (spec §5.5–5.7). One bad tab never stops the rest.
    public func restore(_ session: Session, buffers: [String: String], readFile: (String) -> LoadedFile? = { try? FileIO.read($0) }) {
        documents = []
        untitledNumbers = [:]
        for rec in session.tabs {
            let d = Document(record: rec)
            d.record.bufferFile = nil
            let saved = buffers[rec.id]
            if let path = rec.path {
                let onDisk = FileManager.default.fileExists(atPath: path) ? readFile(path) : nil
                if let saved {
                    d.initialText = saved
                    d.disk = onDisk?.disk ?? rec.base
                    d.readOnly = onDisk?.readOnly ?? false
                    switch SessionTools.reconcile(base: rec.base, disk: onDisk?.disk) {
                    case .inSync: break
                    case .diskChanged: d.banner = .changedOnDisk
                    case .missing: d.banner = .deletedOnDisk
                    }
                } else if let onDisk {
                    d.initialText = onDisk.decoded.text
                    d.disk = onDisk.disk
                    d.readOnly = onDisk.readOnly
                    d.record.base = onDisk.disk
                    d.record.dirty = false
                } else {
                    // Gone: keep the tab, empty, with a banner, so nothing is dropped silently.
                    d.banner = .missingOnRestore
                    d.record.dirty = false
                }
            } else {
                d.initialText = saved ?? ""
                let n = Int(rec.title.split(separator: " ").last ?? "") ?? 1
                untitledNumbers[d.id] = n
            }
            documents.append(d)
        }
        closed = session.closedTabs.map { ClosedTab(record: $0, text: buffers[$0.id]) }
        if documents.isEmpty { newUntitled() }
        activeID = documents.contains { $0.id == session.activeTab } ? session.activeTab : documents.first?.id
    }
}
