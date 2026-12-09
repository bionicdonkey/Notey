import AppKit
import NoteyCore

/// Keeps the session on disk current (spec §5.4): each tab's buffer 1 s after its last edit, the
/// manifest when tabs change (and at most every 5 s for cursor moves), a safety flush every 30 s,
/// and everything synchronously on quit. Writes happen off the main thread except the quit flush.
final class SessionPersister {
    let store: SessionStore
    let workspace: Workspace
    /// Called on the main thread when a write fails (true) or recovers (false).
    var onHealthChange: ((Bool) -> Void)?

    private let queue = DispatchQueue(label: "notey.session", qos: .utility)
    private var bufferWork: [String: DispatchWorkItem] = [:]
    private var manifestWork: DispatchWorkItem?
    private var lastManifest = Date.distantPast
    private var written = Set<String>()
    private var dirtyBuffers = Set<String>()
    private var timer: Timer?
    private var healthy = true
    private var enabled: Bool { Settings.shared.rememberSession }

    init(store: SessionStore, workspace: Workspace) {
        self.store = store
        self.workspace = workspace
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.safetyFlush() }
    }

    deinit { timer?.invalidate() }

    /// A tab's text changed: write its buffer after a pause.
    func edited(_ doc: Document) {
        guard enabled else { return }
        let id = doc.id
        dirtyBuffers.insert(id)
        bufferWork[id]?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.writeBuffer(of: id) }
        bufferWork[id] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
        manifestChanged()
    }

    private func writeBuffer(of id: String) {
        bufferWork[id] = nil
        guard enabled, let doc = workspace.documents.first(where: { $0.id == id }) else { return }
        guard doc.record.needsBuffer(hasText: doc.hasText) else { return }
        let text = doc.text
        let file = TabRecord.bufferFileName(for: id)
        dirtyBuffers.remove(id)
        queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.store.writeBuffer(file, text: text)
                DispatchQueue.main.async { self.written.insert(file); self.report(true) }
            } catch {
                DispatchQueue.main.async { self.dirtyBuffers.insert(id); self.report(false) }
            }
        }
    }

    /// Tabs opened, closed, moved, pinned, saved, or the cursor moved: rewrite the manifest soon.
    func manifestChanged() {
        guard enabled, manifestWork == nil else { return }
        let wait = max(0, 5 - Date().timeIntervalSince(lastManifest))
        let w = DispatchWorkItem { [weak self] in self?.writeManifest() }
        manifestWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (wait > 0 ? min(wait, 5) : 0.2), execute: w)
    }

    private func writeManifest() {
        manifestWork = nil
        guard enabled else { return }
        lastManifest = Date()
        let snap = workspace.snapshot(includeText: false)
        // A manifest must not name a buffer that is not on disk yet.
        var extra = snap.buffers
        for rec in snap.session.tabs {
            if let f = rec.bufferFile, !written.contains(f), let d = workspace.documents.first(where: { $0.id == rec.id }) { extra[f] = d.text }
        }
        let session = snap.session
        queue.async { [weak self] in
            guard let self else { return }
            do {
                for (f, t) in extra { try self.store.writeBuffer(f, text: t) }
                try self.store.saveManifest(session)
                DispatchQueue.main.async { self.written.formUnion(extra.keys); self.report(true) }
            } catch {
                DispatchQueue.main.async { self.report(false) }
            }
        }
    }

    private func safetyFlush() {
        guard enabled else { return }
        for id in dirtyBuffers { writeBuffer(of: id) }
        if workspace.documents.contains(where: { $0.isDirty }) { manifestChanged() }
    }

    private func report(_ ok: Bool) {
        if ok != healthy {
            healthy = ok
            onHealthChange?(ok)
        }
    }

    /// Synchronous: quit, SIGTERM and SIGHUP. No prompts; the next launch restores everything.
    func flushSync() {
        queue.sync {}
        guard enabled else {
            store.clear()
            return
        }
        for w in bufferWork.values { w.cancel() }
        manifestWork?.cancel()
        let snap = workspace.snapshot(includeText: true)
        do {
            for (f, t) in snap.buffers { try store.writeBuffer(f, text: t) }
            try store.saveManifest(snap.session)
            store.removeOrphans(snap.session)
        } catch {
            NSLog("Notey: could not save the session on quit: \(error)")
        }
    }
}
