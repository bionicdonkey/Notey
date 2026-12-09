import AppKit
import NoteyCore

/// The one window: tab strip, banner, editor, status bar. It owns the workspace and the panes and
/// keeps every piece of chrome in step with the active tab.
final class EditorWindowController: NSWindowController, NSWindowDelegate, TabStripDelegate, StatusBarDelegate {
    let workspace = Workspace()
    var persister: SessionPersister!
    var panes: [String: EditorPane] = [:]
    var watchers: [String: FileWatcher] = [:]
    var detectedLanguage: [String: String] = [:]
    var mixedEndingsAsked = Set<String>()
    var invalidBytesConfirmed = Set<String>()
    var sessionWarning = false
    let limits = SizeLimits()

    let tabStrip = TabStripView()
    let banner = BannerView()
    let statusBar = StatusBarView()
    let toast = ToastView()
    lazy var find = FindCoordinator(owner: self)
    let editorHost = NSView()
    var currentPane: EditorPane?
    private var settingsObserver: NSObjectProtocol?

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.minSize = NSSize(width: 420, height: 260)
        w.isRestorable = false
        w.setFrameAutosaveName("NoteyMainWindow")
        if !w.setFrameUsingName("NoteyMainWindow") { w.center() }
        self.init(window: w)
        w.delegate = self
        // Creating the shared settings posts a defaults-changed notification; do it before the
        // observer exists, or the observer would read the settings while they are being created.
        _ = Settings.shared
        buildUI(in: w)
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.settingsChanged()
        }
    }

    deinit { if let o = settingsObserver { NotificationCenter.default.removeObserver(o) } }

    private func buildUI(in w: NSWindow) {
        tabStrip.delegate = self
        statusBar.delegate = self
        tabStrip.translatesAutoresizingMaskIntoConstraints = false
        banner.translatesAutoresizingMaskIntoConstraints = false
        editorHost.translatesAutoresizingMaskIntoConstraints = false
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        toast.translatesAutoresizingMaskIntoConstraints = false
        let findBar = find.bar
        findBar.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        w.contentView = content
        for v in [tabStrip, banner, findBar, editorHost, statusBar, toast] { content.addSubview(v) }
        NSLayoutConstraint.activate([
            tabStrip.topAnchor.constraint(equalTo: content.topAnchor),
            tabStrip.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabStrip.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tabStrip.heightAnchor.constraint(equalToConstant: 32),
            banner.topAnchor.constraint(equalTo: tabStrip.bottomAnchor),
            banner.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            findBar.topAnchor.constraint(equalTo: banner.bottomAnchor),
            findBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            editorHost.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            editorHost.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            editorHost.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            editorHost.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),
            toast.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: statusBar.topAnchor, constant: -14),
        ])
        installToolbar(in: w)
    }

    // MARK: start up

    func start() {
        let store = SessionStore(dir: SessionStore.defaultDir())
        let loaded = store.load()
        workspace.recent.items = (UserDefaults.standard.stringArray(forKey: "recentFiles") ?? [])
        switch loaded.source {
        case .fresh: workspace.newUntitled()
        default:
            workspace.restore(loaded.session, buffers: store.readAllBuffers(loaded.session))
            store.removeOrphans(loaded.session)
        }
        persister = SessionPersister(store: store, workspace: workspace)
        persister.onHealthChange = { [weak self] ok in
            self?.sessionWarning = !ok
            self?.refreshChrome()
        }
        for d in workspace.documents { prepare(d) }
        showActive()
        switch loaded.source {
        case .newer(let v): toast.show("Your saved tabs were written by a newer Notey (format \(v)); they were left untouched.")
        case .quarantined: toast.show("The saved session was unreadable and was moved aside.")
        default: break
        }
    }

    // MARK: panes

    /// Detects the language and indentation and starts watching the file.
    func prepare(_ d: Document) {
        detectedLanguage[d.id] = nil
        redetectLanguage(d)
        watch(d)
    }

    func redetectLanguage(_ d: Document) {
        let text = d.text
        let lines = text.prefix(4096).split(separator: "\n", omittingEmptySubsequences: false)
        let head = lines.prefix(5).joined(separator: "\n")
        let tail = String(text.suffix(2048)).split(separator: "\n", omittingEmptySubsequences: false).suffix(5).joined(separator: "\n")
        let name = d.path.map { ($0 as NSString).lastPathComponent }
        detectedLanguage[d.id] = Languages.guess(fileName: name, head: head, tail: tail)
    }

    func effectiveLanguage(_ d: Document) -> String? { d.record.language ?? detectedLanguage[d.id] }

    func pane(for d: Document) -> EditorPane {
        if let p = panes[d.id] { return p }
        let p = EditorPane(doc: d)
        p.textView.indentOverride = TextOps.detectIndent(String(d.initialText.prefix(65536)))
        p.onEdit = { [weak self] pane in
            guard let self else { return }
            if pane.doc.isUntitled, pane.doc.record.language == nil, self.workspace.active === pane.doc { self.redetectLanguage(pane.doc) }
            if self.workspace.active === pane.doc { self.find.textEdited() }
            self.persister.edited(pane.doc)
            self.updateTabsAndWindow()
        }
        p.textView.onEscape = { [weak self] in
            guard let self, self.find.isOpen else { return false }
            self.find.close()
            return true
        }
        p.onSelection = { [weak self] pane in
            guard let self, self.workspace.active === pane.doc else { return }
            self.find.selectionMoved()
            self.updateStatus()
            self.persister.manifestChanged()
        }
        panes[d.id] = p
        return p
    }

    func pruneUnusedPanes() {
        let live = Set(workspace.documents.map(\.id))
        for id in panes.keys where !live.contains(id) {
            panes[id]?.scrollView.removeFromSuperview()
            panes[id] = nil
            watchers[id]?.stop()
            watchers[id] = nil
            detectedLanguage[id] = nil
            mixedEndingsAsked.remove(id)
            invalidBytesConfirmed.remove(id)
        }
    }

    func showActive() {
        pruneUnusedPanes()
        guard let doc = workspace.active else { return }
        let p = pane(for: doc)
        if currentPane !== p {
            currentPane?.scrollView.removeFromSuperview()
            p.scrollView.translatesAutoresizingMaskIntoConstraints = false
            editorHost.addSubview(p.scrollView)
            NSLayoutConstraint.activate([
                p.scrollView.topAnchor.constraint(equalTo: editorHost.topAnchor),
                p.scrollView.bottomAnchor.constraint(equalTo: editorHost.bottomAnchor),
                p.scrollView.leadingAnchor.constraint(equalTo: editorHost.leadingAnchor),
                p.scrollView.trailingAnchor.constraint(equalTo: editorHost.trailingAnchor),
            ])
            currentPane = p
            p.setWordWrap(Settings.shared.wordWrap)
        }
        refreshChrome()
        if find.isOpen { find.tabChanged() } else { window?.makeFirstResponder(p.textView) }
        persister?.manifestChanged()
    }

    // MARK: chrome

    func refreshChrome() {
        updateTabsAndWindow()
        updateBanner()
        updateStatus()
    }

    func updateTabsAndWindow() {
        tabStrip.items = workspace.documents.map {
            TabItem(id: $0.id, title: workspace.displayTitle($0), path: $0.path, dirty: $0.isDirty, pinned: $0.record.pinned, readOnly: $0.readOnly)
        }
        tabStrip.activeID = workspace.activeID
        guard let d = workspace.active, let w = window else { return }
        w.title = workspace.displayTitle(d)
        w.subtitle = d.path.map { (($0 as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath } ?? "Unsaved"
        w.isDocumentEdited = d.isDirty
        w.representedURL = d.path.map { URL(fileURLWithPath: $0) }
    }

    func updateBanner() {
        guard let d = workspace.active else { return banner.hide() }
        let name = d.record.title
        switch d.banner {
        case .changedOnDisk?:
            banner.show("“\(name)” changed on disk.", actions: [("Reload", { [weak self] in self?.reload(d, force: true) }), ("Keep mine", { [weak self] in self?.keepMine(d) })])
        case .deletedOnDisk?:
            banner.show("“\(name)” was deleted or moved.", actions: [("Save As…", { [weak self] in self?.saveAs(d) }), ("Close", { [weak self] in self?.close(d.id) })])
        case .missingOnRestore?:
            banner.show("“\(name)” no longer exists.", actions: [("Save As…", { [weak self] in self?.saveAs(d) }), ("Close", { [weak self] in self?.close(d.id) })])
        case .guessedEncoding(let enc)?:
            banner.show("Opened as \(enc) (a guess).", actions: [("Reopen with Encoding…", { [weak self] in self?.chooseReopenEncoding(d) }), ("Dismiss", { [weak self] in self?.dismissBanner(d) })])
        case .invalidBytes?:
            banner.show("Some bytes were not valid and were replaced; saving will write the replacement characters.", actions: [("Dismiss", { [weak self] in self?.dismissBanner(d) })])
        case .sessionNotSaved?, nil:
            if sessionWarning {
                banner.show("Can’t save your session — unsaved tabs may be lost on quit.", actions: [])
            } else {
                banner.hide()
            }
        }
    }

    func dismissBanner(_ d: Document) {
        d.banner = nil
        updateBanner()
    }

    func updateStatus() {
        guard let d = workspace.active, let p = pane(forActive: d) else { return }
        let (line, col) = p.cursorPosition()
        var pos = "Ln \(line + 1), Col \(col + 1)"
        let sel = p.textView.selectedRange()
        if sel.length > 0 {
            let lines = (p.textView.string as NSString).substring(with: sel).split(separator: "\n", omittingEmptySubsequences: false).count
            pos += lines > 1 ? " (\(lines) lines)" : " (\(sel.length) selected)"
        }
        let indent: String
        switch p.textView.indentStyle {
        case .tabs: indent = "Tabs"
        case .spaces(let n): indent = "Spaces: \(n)"
        }
        var enc = d.encoding.label
        if d.record.bom && d.encoding != .utf8 || (d.encoding == .utf8 && d.record.bom) { enc += d.encoding == .utf8 ? " with BOM" : "" }
        var guess = false
        if case .guessedEncoding? = d.banner { guess = true }
        var note: String?
        if d.readOnly { note = "Read-only" } else if d.largeFile { note = "Large file" }
        panes[d.id]?.language = effectiveLanguage(d)
        statusBar.update(position: pos, language: Languages.displayName(effectiveLanguage(d)), indentation: indent, encoding: enc,
                         encodingIsGuess: guess, lineEnding: d.record.lineEnding.label, zoom: "\(Int((Settings.shared.zoom * 100).rounded()))%", note: note)
    }

    private func pane(forActive d: Document) -> EditorPane? { panes[d.id] }

    func settingsChanged() {
        Settings.shared.applyAppearance()
        for p in panes.values { p.applySettings() }
        updateStatus()
    }

    func toastMessage(_ s: String) { toast.show(s) }

    // MARK: tab strip delegate

    func tabStrip(_ strip: TabStripView, didSelect id: String) {
        workspace.activeID = id
        showActive()
    }

    func tabStrip(_ strip: TabStripView, didRequestClose id: String) { close(id) }

    func tabStrip(_ strip: TabStripView, didMove id: String, to index: Int) {
        workspace.move(id, to: index)
        updateTabsAndWindow()
        persister.manifestChanged()
    }

    func tabStripDidRequestNewTab(_ strip: TabStripView) { newTab(nil) }

    func tabStrip(_ strip: TabStripView, menuFor id: String) -> NSMenu? { tabContextMenu(for: id) }

    // MARK: window delegate

    func windowDidResignKey(_ notification: Notification) { persister?.manifestChanged() }

    func windowDidResize(_ notification: Notification) {
        if let p = currentPane, Settings.shared.wordWrap { p.setWordWrap(true) }
    }

    // MARK: toolbar

    func statusBarDidClickZoom(_ bar: StatusBarView) { zoomReset(nil) }
}
