import AppKit
import NoteyCore

/// Context menus, the status-bar pickers, the toolbar, and menu validation.
extension EditorWindowController: NSMenuItemValidation, NSToolbarDelegate, NSToolbarItemValidation {
    // MARK: tab context menu

    func tabContextMenu(for id: String) -> NSMenu? {
        guard let d = workspace.documents.first(where: { $0.id == id }) else { return nil }
        let m = NSMenu()
        func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let i = ClosureItem(title: title, action: action)
            i.isEnabled = enabled
            m.addItem(i)
        }
        add("Save") { [weak self] in self?.save(d) }
        add("Save As…") { [weak self] in self?.saveAs(d) }
        m.addItem(.separator())
        add("Close") { [weak self] in self?.close(id) }
        add("Close Others", enabled: workspace.documents.count > 1) { [weak self] in self?.closeOthers(id) }
        let idx = workspace.documents.firstIndex { $0.id == id } ?? 0
        add("Close to the Right", enabled: idx + 1 < workspace.documents.count) { [weak self] in self?.closeToTheRight(of: id) }
        m.addItem(.separator())
        add(d.record.pinned ? "Unpin Tab" : "Pin Tab") { [weak self] in self?.workspace.togglePin(id); self?.refreshChrome(); self?.persister.manifestChanged() }
        m.addItem(.separator())
        add("Copy Path", enabled: d.path != nil) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.path ?? "", forType: .string) }
        add("Copy Name") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.path.map { ($0 as NSString).lastPathComponent } ?? d.record.title, forType: .string) }
        add("Show in Finder", enabled: d.path != nil) { if let p = d.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } }
        m.addItem(.separator())
        add("Reload from Disk", enabled: d.path != nil) { [weak self] in self?.reload(d, force: false) }
        add("Rename…", enabled: d.path != nil) { [weak self] in self?.renameFile(d) }
        return m
    }

    // MARK: status-bar menus

    func statusBar(_ bar: StatusBarView, menuFor item: StatusItem) -> NSMenu? {
        guard let d = workspace.active, let p = currentPane else { return nil }
        let m = NSMenu()
        func add(_ title: String, checked: Bool = false, enabled: Bool = true, to menu: NSMenu? = nil, _ action: @escaping () -> Void) {
            let i = ClosureItem(title: title, action: action)
            i.state = checked ? .on : .off
            i.isEnabled = enabled
            (menu ?? m).addItem(i)
        }
        switch item {
        case .language:
            add("Auto Detect", checked: d.record.language == nil) { [weak self] in
                d.record.language = nil
                self?.redetectLanguage(d)
                self?.refreshChrome()
                self?.persister.manifestChanged()
            }
            m.addItem(.separator())
            for l in Languages.all {
                add(l.name, checked: effectiveLanguage(d) == l.id && d.record.language != nil) { [weak self] in
                    d.record.language = l.id
                    self?.refreshChrome()
                    self?.persister.manifestChanged()
                }
            }
        case .indentation:
            let cur = p.textView.indentStyle
            add("Tabs", checked: cur == .tabs) { [weak self] in p.textView.indentOverride = .tabs; self?.updateStatus() }
            m.addItem(.separator())
            for n in [2, 3, 4, 8] { add("Spaces: \(n)", checked: cur == .spaces(n)) { [weak self] in p.textView.indentOverride = .spaces(n); self?.updateStatus() } }
            m.addItem(.separator())
            add("Use Preferences", checked: false) { [weak self] in p.textView.indentOverride = nil; self?.updateStatus() }
        case .encoding:
            let reopen = NSMenu(), save = NSMenu()
            for e in TextEncoding.all {
                add(e.label, checked: e == d.encoding, to: reopen) { [weak self] in self?.reload(d, force: false, encoding: e) }
                add(e.label, checked: e == d.encoding, to: save) { [weak self] in self?.setSaveEncoding(d, e) }
            }
            let r = NSMenuItem(title: "Reopen with Encoding", action: nil, keyEquivalent: "")
            r.submenu = reopen
            r.isEnabled = d.path != nil
            m.addItem(r)
            let s = NSMenuItem(title: "Save with Encoding", action: nil, keyEquivalent: "")
            s.submenu = save
            m.addItem(s)
            m.addItem(.separator())
            add("UTF-8 with BOM", checked: d.encoding == .utf8 && d.record.bom, enabled: d.encoding == .utf8) { [weak self] in
                d.record.bom.toggle()
                d.isDirty = true
                self?.refreshChrome()
            }
            add("Check Conversion") { [weak self] in self?.checkConversion(d) }
        case .lineEnding:
            for e in [LineEnding.lf, .crlf, .cr] {
                add(e.label, checked: d.record.lineEnding == e) { [weak self] in
                    d.record.lineEnding = e
                    d.isDirty = true
                    self?.mixedEndingsAsked.remove(d.id)
                    self?.persister.edited(d)
                    self?.refreshChrome()
                }
            }
        case .zoom: return nil
        }
        return m
    }

    func setSaveEncoding(_ d: Document, _ e: TextEncoding) {
        d.encoding = e
        if !(e == .utf8) { d.record.bom = e.isUnicode ? d.record.bom || e != .utf8 : false }
        d.isDirty = true
        persister.edited(d)
        refreshChrome()
        let bad = Encodings.checkConvertible(currentPane?.text ?? "", e)
        if !bad.isEmpty { toastMessage("\(bad.count) character\(bad.count == 1 ? "" : "s") can’t be saved as \(e.label).") }
    }

    func chooseSaveEncoding(_ d: Document) {
        guard let m = statusBar(statusBar, menuFor: .encoding), let item = m.items.first(where: { $0.title == "Save with Encoding" })?.submenu else { return }
        item.popUp(positioning: nil, at: .zero, in: window?.contentView)
    }

    func chooseReopenEncoding(_ d: Document) {
        guard let m = statusBar(statusBar, menuFor: .encoding), let item = m.items.first(where: { $0.title == "Reopen with Encoding" })?.submenu else { return }
        item.popUp(positioning: nil, at: NSPoint(x: 20, y: (window?.contentView?.bounds.height ?? 400) - 80), in: window?.contentView)
    }

    func checkConversion(_ d: Document) {
        guard let p = currentPane else { return }
        let bad = Encodings.checkConvertible(p.text, d.encoding)
        guard let first = bad.first else { return toastMessage("Everything can be saved as \(d.encoding.label).") }
        p.goTo(line: first.line - 1, column: first.column - 1)
        toastMessage("\(bad.count) character\(bad.count == 1 ? "" : "s") can’t be saved as \(d.encoding.label); first at line \(first.line).")
    }

    // MARK: toolbar

    func installToolbar(in w: NSWindow) {
        let t = NSToolbar(identifier: "NoteyQuickActions")
        t.delegate = self
        t.displayMode = .iconOnly
        t.allowsUserCustomization = true
        t.autosavesConfiguration = true
        w.toolbar = t
        w.toolbarStyle = .unified
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { QuickActions.defaultIDs }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { QuickActions.allowedIDs }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let a = QuickActions.action(for: id) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = a.label
        item.paletteLabel = a.label
        item.toolTip = a.tip
        item.image = QuickActions.image(for: a)
        item.isBordered = true
        item.target = self
        item.action = #selector(quickAction(_:))
        return item
    }

    /// Every toolbar button comes here; what it does depends on the action it stands for.
    @objc func quickAction(_ sender: NSToolbarItem) {
        guard let a = QuickActions.action(for: sender.itemIdentifier) else { return }
        switch a.kind {
        case .responder(let sel):
            if let tv = currentPane?.textView { window?.makeFirstResponder(tv) }
            NSApp.sendAction(sel, to: nil, from: sender)
        case .controller(let sel):
            perform(sel, with: sender)
        case .line(let op):
            if let tv = textView { run(op, in: tv) }
        }
    }

    @objc func undoEdit(_ sender: Any?) { textView?.undoManager?.undo() }
    @objc func redoEdit(_ sender: Any?) { textView?.undoManager?.redo() }

    /// Back to the starting set of buttons.
    @objc func restoreDefaultToolbar(_ sender: Any?) {
        guard let t = window?.toolbar else { return }
        while !t.items.isEmpty { t.removeItem(at: 0) }
        for (i, id) in QuickActions.defaultIDs.enumerated() { t.insertItem(withItemIdentifier: id, at: i) }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard let a = QuickActions.action(for: item.itemIdentifier) else { return true }
        let d = workspace.active
        switch a.id {
        case "reload": return d?.path != nil
        case "save", "save-all": return d != nil
        case "undo": return textView?.undoManager?.canUndo ?? false
        case "redo": return textView?.undoManager?.canRedo ?? false
        case "cut", "copy", "paste", "indent", "unindent", "comment", "duplicate", "delete-line", "sort", "upper", "lower":
            return textView?.isEditable ?? false || a.id == "copy"
        default: return true
        }
    }

    // MARK: validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let d = workspace.active
        switch item.action {
        case #selector(reloadFromDisk(_:)): return d?.path != nil
        case #selector(reopenClosedTab(_:)): return !workspace.closed.isEmpty
        case #selector(saveDocument(_:)): return d != nil
        case #selector(toggleWordWrap(_:)): item.state = Settings.shared.wordWrap ? .on : .off
        case #selector(toggleLineNumbers(_:)): item.state = Settings.shared.lineNumbers ? .on : .off
        case #selector(toggleHighlightLine(_:)): item.state = Settings.shared.highlightLine ? .on : .off
        case #selector(togglePinTab(_:)): item.title = d?.record.pinned == true ? "Unpin Tab" : "Pin Tab"
        case #selector(selectTab(_:)): return item.tag <= workspace.documents.count
        case #selector(zoomIn(_:)): return Settings.shared.zoom < 4.0
        case #selector(zoomOut(_:)): return Settings.shared.zoom > 0.5
        default: break
        }
        return true
    }
}

/// A menu item that runs a closure.
final class ClosureItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}
