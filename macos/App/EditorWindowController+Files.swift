import AppKit
import NoteyCore

/// Opening, saving, reloading, closing and watching files.
extension EditorWindowController {
    // MARK: alerts

    func alert(_ message: String, detail: String? = nil, buttons: [String] = ["OK"], style: NSAlert.Style = .warning) -> NSApplication.ModalResponse {
        let a = NSAlert()
        a.messageText = message
        if let detail { a.informativeText = detail }
        a.alertStyle = style
        for b in buttons { a.addButton(withTitle: b) }
        return a.runModal()
    }

    func report(_ message: String, error: Error) {
        _ = alert(message, detail: (error as NSError).localizedDescription)
    }

    // MARK: opening

    @objc func newTab(_ sender: Any?) {
        workspace.newUntitled()
        for d in workspace.documents where panes[d.id] == nil { prepare(d) }
        showActive()
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.beginSheetModal(for: window!) { [weak self] r in
            guard r == .OK else { return }
            self?.open(urls: panel.urls)
        }
    }

    func open(urls: [URL], line: Int? = nil) {
        for u in urls { _ = open(path: u.path, line: line) }
    }

    @discardableResult
    func open(path: String, line: Int? = nil) -> Bool {
        let name = (path as NSString).lastPathComponent
        let size = ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber)?.uint64Value ?? 0
        let tier = limits.classify(size)
        if workspace.document(forPath: path) == nil {
            if tier == .refuse {
                _ = alert("“\(name)” is too large to open.", detail: "Notey does not open files over \(limits.refuse >> 20) MB.")
                return false
            }
            if tier == .veryLarge, alert("“\(name)” is \(size >> 20) MB.", detail: "Opening it may be slow, and highlighting and match counting will be off.", buttons: ["Open Anyway", "Cancel"]) != .alertFirstButtonReturn {
                return false
            }
        }
        let loaded: LoadedFile
        do { loaded = try FileIO.read(path) } catch {
            report("Could not open “\(name)”.", error: error)
            return false
        }
        if loaded.binary, workspace.document(forPath: path) == nil,
           alert("“\(name)” looks like a binary file.", detail: "Opening it will show replacement characters, and the tab will be read-only.", buttons: ["Open Anyway", "Cancel"]) != .alertFirstButtonReturn {
            return false
        }
        let (doc, existing) = workspace.add(file: path, loaded: loaded)
        if !existing {
            doc.largeFile = tier != .normal
            prepare(doc)
            if loaded.decoded.mixedEndings, !loaded.binary {
                mixedEndingsAsked.insert(doc.id)  // asked again on first save
            }
        }
        UserDefaults.standard.set(workspace.recent.items, forKey: "recentFiles")
        NSDocumentController.shared.noteNewRecentDocumentURL(URL(fileURLWithPath: path))
        showActive()
        if let line, let p = panes[doc.id] { p.goTo(line: line - 1, column: nil) }
        return true
    }

    // MARK: saving

    @objc func saveDocument(_ sender: Any?) { if let d = workspace.active { save(d) } }
    @objc func saveDocumentAs(_ sender: Any?) { if let d = workspace.active { saveAs(d) } }

    @objc func saveAllDocuments(_ sender: Any?) {
        func next(_ list: [Document]) {
            guard let d = list.first else { return }
            save(d) { ok in if ok { next(Array(list.dropFirst())) } }
        }
        next(workspace.documents.filter { $0.isDirty })
    }

    func save(_ d: Document, completion: ((Bool) -> Void)? = nil) {
        guard let path = d.path, !d.readOnly || FileIO.canWrite(path) else { return saveAs(d, completion: completion) }
        completion?(write(d, to: path))
    }

    func saveAs(_ d: Document, completion: ((Bool) -> Void)? = nil) {
        guard let w = window else { return completion?(false) ?? () }
        workspace.activeID = d.id
        showActive()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = d.path.map { ($0 as NSString).lastPathComponent } ?? d.record.title
        if let p = d.path { panel.directoryURL = URL(fileURLWithPath: (p as NSString).deletingLastPathComponent) }
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: w) { [weak self] r in
            guard let self, r == .OK, let url = panel.url else { return completion?(false) ?? () }
            if let other = self.workspace.document(forPath: url.path), other !== d {
                _ = self.alert("“\(url.lastPathComponent)” is open in another tab.", detail: "Close that tab first, or choose another name.")
                return completion?(false) ?? ()
            }
            let previous = (d.path, d.record.title)
            self.workspace.didAssign(path: url.path, to: d)
            if self.write(d, to: url.path) {
                if d.record.language == nil { self.redetectLanguage(d) }
                self.watch(d)
                UserDefaults.standard.set(self.workspace.recent.items, forKey: "recentFiles")
                self.refreshChrome()
                completion?(true)
            } else {
                // Nothing was written: the tab keeps what it was.
                d.record.path = previous.0
                d.record.title = previous.1
                self.refreshChrome()
                completion?(false)
            }
        }
    }

    /// Encodes and writes. A failed save leaves the tab dirty and reports the OS error.
    private func write(_ d: Document, to path: String) -> Bool {
        guard let p = panes[d.id] else { return false }
        var text = p.text
        if Settings.shared.ensureFinalNewline, !text.isEmpty, !text.hasSuffix("\n") {
            p.textView.replace(NSRange(location: (text as NSString).length, length: 0), with: "\n")
            text += "\n"
        }
        let name = (path as NSString).lastPathComponent
        let bad = Encodings.checkConvertible(text, d.encoding)
        if !bad.isEmpty {
            let list = bad.prefix(10).map { "line \($0.line), column \($0.column): “\($0.ch)”" }.joined(separator: "\n")
            let more = bad.count > 10 ? "\n…and \(bad.count - 10) more" : ""
            switch alert("\(bad.count) character\(bad.count == 1 ? "" : "s") cannot be saved as \(d.encoding.label).",
                         detail: "They would be replaced with “?”.\n\n\(list)\(more)", buttons: ["Save Anyway", "Choose Another Encoding", "Cancel"]) {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn:
                chooseSaveEncoding(d)
                return false
            default: return false
            }
        }
        if d.banner == .invalidBytes, !invalidBytesConfirmed.contains(d.id) {
            guard alert("“\(name)” had bytes that were not valid.", detail: "Saving writes the replacement characters (�) in their place.", buttons: ["Save", "Cancel"]) == .alertFirstButtonReturn else { return false }
            invalidBytesConfirmed.insert(d.id)
        }
        if mixedEndingsAsked.remove(d.id) != nil {
            guard alert("“\(name)” has mixed line endings.", detail: "Saving converts every line ending to \(d.record.lineEnding.label).", buttons: ["Convert and Save", "Cancel"]) == .alertFirstButtonReturn else {
                mixedEndingsAsked.insert(d.id)
                return false
            }
        }
        do {
            let state = try FileIO.save(path, text: text, encoding: d.encoding, bom: d.record.bom, ending: d.record.lineEnding)
            d.disk = state
            d.record.base = state
            d.isDirty = false
            d.readOnly = false
            panes[d.id]?.textView.isReadOnlyTab = false
            if d.banner == .changedOnDisk || d.banner == .deletedOnDisk || d.banner == .missingOnRestore || d.banner == .invalidBytes { d.banner = nil }
            workspace.recent.push(d.path ?? path)
            persister.edited(d)
            persister.manifestChanged()
            refreshChrome()
            return true
        } catch {
            report("Could not save “\(name)”.", error: error)
            return false
        }
    }

    // MARK: reloading and watching

    @objc func reloadFromDisk(_ sender: Any?) { if let d = workspace.active { reload(d, force: false) } }

    func reload(_ d: Document, force: Bool, encoding: TextEncoding? = nil) {
        guard let path = d.path, let p = panes[d.id] else { return }
        if d.isDirty, !force, alert("Reload “\(d.record.title)” from disk?", detail: "Your unsaved changes will be lost.", buttons: ["Reload", "Cancel"]) != .alertFirstButtonReturn { return }
        let loaded: LoadedFile
        do { loaded = try FileIO.read(path, forced: encoding) } catch {
            report("Could not reload “\(d.record.title)”.", error: error)
            return
        }
        let line = p.cursorPosition()
        d.record.encoding = loaded.decoded.encoding.name
        d.record.bom = loaded.decoded.bom
        d.record.lineEnding = loaded.decoded.lineEnding
        d.record.base = loaded.disk
        d.disk = loaded.disk
        d.readOnly = loaded.readOnly
        d.isDirty = false
        d.banner = loaded.decoded.hadErrors ? .invalidBytes : (encoding == nil && loaded.decoded.confidence == .guessed ? .guessedEncoding(loaded.decoded.encoding.label) : nil)
        p.load(loaded.decoded.text)
        p.textView.isReadOnlyTab = d.readOnly
        p.goTo(line: line.line, column: line.column)
        persister.edited(d)
        refreshChrome()
    }

    func keepMine(_ d: Document) {
        if let path = d.path, let state = try? FileIO.diskState(of: path) {
            d.disk = state
            d.record.base = state
        }
        d.isDirty = true
        d.banner = nil
        persister.manifestChanged()
        refreshChrome()
    }

    func watch(_ d: Document) {
        watchers[d.id]?.stop()
        watchers[d.id] = nil
        guard let path = d.path else { return }
        let id = d.id
        watchers[id] = FileWatcher(path: path) { [weak self] in self?.fileChanged(id) }
    }

    func fileChanged(_ id: String) {
        guard let d = workspace.documents.first(where: { $0.id == id }), let path = d.path else { return }
        guard FileManager.default.fileExists(atPath: path) else {
            if d.banner != .deletedOnDisk {
                d.banner = .deletedOnDisk
                if workspace.active === d { updateBanner() }
            }
            return
        }
        guard let now = try? FileIO.diskState(of: path) else { return }
        if let known = d.disk {
            // Our own save recorded exactly this state; touching a file without changing it is not a change.
            if known.size == now.size && known.mtimeNs == now.mtimeNs { return }
            if known.sha256 == now.sha256 {
                d.disk = now
                d.record.base = now
                return
            }
        }
        if d.banner == .deletedOnDisk { d.banner = nil }
        if d.isDirty {
            d.banner = .changedOnDisk
            if workspace.active === d { updateBanner() }
        } else {
            reload(d, force: true)
            toastMessage("Reloaded “\(d.record.title)”")
        }
    }

    // MARK: closing

    @objc func closeTab(_ sender: Any?) { if let d = workspace.active { close(d.id) } }

    func close(_ id: String, force: Bool = false) {
        guard let d = workspace.documents.first(where: { $0.id == id }) else { return }
        if d.isDirty, !force {
            workspace.activeID = id
            showActive()
            switch alert("Do you want to save the changes to “\(d.record.title)”?", detail: "Your changes will be lost if you don’t save them.", buttons: ["Save", "Discard", "Cancel"]) {
            case .alertFirstButtonReturn:
                save(d) { [weak self] ok in if ok { self?.close(id, force: true) } }
                return
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        workspace.close(id)
        for n in workspace.documents where panes[n.id] == nil { prepare(n) }
        showActive()
    }

    @objc func reopenClosedTab(_ sender: Any?) {
        guard let d = workspace.reopenClosed() else { return }
        d.isDirty = d.record.dirty || (d.isUntitled && d.hasText)
        prepare(d)
        showActive()
    }

    func closeOthers(_ id: String) {
        for d in workspace.documents where d.id != id && !d.record.pinned {
            if d.isDirty { workspace.activeID = d.id; showActive(); if !confirmDiscard(d) { return } }
            workspace.close(d.id)
        }
        showActive()
    }

    func closeToTheRight(of id: String) {
        guard let i = workspace.documents.firstIndex(where: { $0.id == id }) else { return }
        for d in workspace.documents[(i + 1)...] where !d.record.pinned {
            if d.isDirty { workspace.activeID = d.id; showActive(); if !confirmDiscard(d) { return } }
            workspace.close(d.id)
        }
        showActive()
    }

    private func confirmDiscard(_ d: Document) -> Bool {
        switch alert("Do you want to save the changes to “\(d.record.title)”?", buttons: ["Save", "Discard", "Cancel"]) {
        case .alertFirstButtonReturn:
            var saved = false
            if let path = d.path, FileIO.canWrite(path) { saved = write(d, to: path) }
            return saved
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    // MARK: tab actions

    func renameFile(_ d: Document) {
        guard let path = d.path else { return }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = (path as NSString).lastPathComponent
        let a = NSAlert()
        a.messageText = "Rename “\(field.stringValue)”"
        a.accessoryView = field
        a.addButton(withTitle: "Rename")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty, !field.stringValue.contains("/") else { return }
        let target = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(field.stringValue)
        guard target != path else { return }
        if FileManager.default.fileExists(atPath: target) {
            _ = alert("“\(field.stringValue)” already exists.")
            return
        }
        do {
            try FileManager.default.moveItem(atPath: path, toPath: target)
            workspace.didAssign(path: target, to: d)
            if let s = try? FileIO.diskState(of: target) { d.disk = s; d.record.base = s }
            redetectLanguage(d)
            watch(d)
            refreshChrome()
        } catch {
            report("Could not rename “\((path as NSString).lastPathComponent)”.", error: error)
        }
    }
}
