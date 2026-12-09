import AppKit

/// `NOTEY_SNAPSHOT=/path/to/out.png` renders the window's content to a PNG a moment after launch
/// and quits. It draws the views itself, so it needs no Screen Recording permission, which makes
/// it usable from an ssh session. Not offered in the UI.
enum Snapshot {
    static func installIfRequested(for controller: EditorWindowController) {
        guard let path = ProcessInfo.processInfo.environment["NOTEY_SNAPSHOT"], !path.isEmpty else { return }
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
