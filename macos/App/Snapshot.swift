import AppKit

/// `NOTEY_SNAPSHOT=/path/to/out.png` renders the window's content to a PNG a moment after launch
/// and quits. It draws the views itself, so it needs no Screen Recording permission, which makes
/// it usable from an ssh session. Not offered in the UI.
enum Snapshot {
    static func installIfRequested(for controller: EditorWindowController) {
        guard let path = ProcessInfo.processInfo.environment["NOTEY_SNAPSHOT"], !path.isEmpty else { return }
        let env = ProcessInfo.processInfo.environment
        if let q = env["NOTEY_SNAPSHOT_FIND"], !q.isEmpty {
            // Opens the find bar with a query (and a replacement) so its look can be checked.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let replace = env["NOTEY_SNAPSHOT_REPLACE"]
                controller.find.show(replace: replace != nil)
                controller.find.bar.findField.stringValue = q
                if let replace { controller.find.bar.replaceField.stringValue = replace }
                if env["NOTEY_SNAPSHOT_REGEX"] != nil { controller.find.bar.setOptions(caseSensitive: false, wholeWord: false, regex: true) }
                if env["NOTEY_SNAPSHOT_ALLTABS"] != nil { controller.find.bar.scope = .allTabs }
                controller.find.findQueryChanged()
            }
        }
        let delay = Double(ProcessInfo.processInfo.environment["NOTEY_SNAPSHOT_DELAY"] ?? "") ?? 1.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            write(controller.window, to: path)
            controller.persister?.flushSync()
            NSApp.terminate(nil)
        }
    }

    static func write(_ window: NSWindow?, to path: String) {
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: path)) }
    }
}
