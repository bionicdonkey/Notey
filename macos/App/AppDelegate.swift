import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var controller: EditorWindowController?
    private var pending: [(path: String, line: Int?)] = []
    private var signalSources: [DispatchSourceSignal] = []
    private var preferences: PreferencesWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
        Settings.shared.applyAppearance()
        NSApp.mainMenu = MainMenu.build(appDelegate: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let c = EditorWindowController()
        controller = c
        c.start()
        c.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        for arg in launchArguments() { pending.append(arg) }
        for p in pending { c.open(path: p.path, line: p.line) }
        pending = []
        installSignalHandlers()
        Snapshot.installIfRequested(for: c)
    }

    /// `notey FILE`, `notey +LINE FILE` and `notey FILE:LINE` (spec §3.12).
    private func launchArguments() -> [(path: String, line: Int?)] {
        var out: [(String, Int?)] = []
        var line: Int?
        for a in CommandLine.arguments.dropFirst() {
            if a.hasPrefix("-") { continue }  // -NSDocumentRevisionsDebugMode and friends
            if a.hasPrefix("+"), let n = Int(a.dropFirst()) { line = n; continue }
            var path = a
            var l = line
            if !FileManager.default.fileExists(atPath: a), let colon = a.lastIndex(of: ":"), let n = Int(a[a.index(after: colon)...]) {
                path = String(a[..<colon])
                l = n
            }
            if FileManager.default.fileExists(atPath: path) { out.append((path, l)) }
            line = nil
        }
        return out
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let c = controller {
            c.open(urls: urls)
            c.showWindow(nil)
        } else {
            pending += urls.map { ($0.path, nil) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting never asks about unsaved work: it is all in the session and comes back next time.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controller?.persister?.flushSync()
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showWindow(nil)
        return true
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGHUP, SIGINT] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            s.setEventHandler { [weak self] in
                self?.controller?.persister?.flushSync()
                exit(0)
            }
            s.resume()
            signalSources.append(s)
        }
    }

    // MARK: menu actions

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Notey",
            .credits: NSAttributedString(string: "A tabbed text editor that keeps your tabs, even the unsaved ones.\nGPL-3.0-or-later"),
        ])
    }

    @objc func showPreferences(_ sender: Any?) {
        if preferences == nil { preferences = PreferencesWindowController() }
        preferences?.showWindow(nil)
        preferences?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func openHomepage(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://github.com/ZorinOS/NoteyMcNoteface")!)
    }

    // MARK: open recent

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "Open Recent", let c = controller else { return }
        menu.removeAllItems()
        for path in c.workspace.recent.items {
            let exists = FileManager.default.fileExists(atPath: path)
            let item = ClosureItem(title: (path as NSString).lastPathComponent) { [weak c] in
                guard let c else { return }
                if !c.open(path: path) {
                    c.workspace.recent.remove(path)
                    UserDefaults.standard.set(c.workspace.recent.items, forKey: "recentFiles")
                }
            }
            item.toolTip = path
            item.isEnabled = exists
            menu.addItem(item)
        }
        if menu.items.isEmpty { let none = NSMenuItem(title: "No Recent Files", action: nil, keyEquivalent: ""); none.isEnabled = false; menu.addItem(none) }
        menu.addItem(.separator())
        menu.addItem(ClosureItem(title: "Clear Menu") { [weak c] in
            c?.workspace.recent.clear()
            UserDefaults.standard.set([String](), forKey: "recentFiles")
            NSDocumentController.shared.clearRecentDocuments(nil)
        })
    }
}
