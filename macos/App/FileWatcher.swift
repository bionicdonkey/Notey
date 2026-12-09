import Foundation

/// Watches one file for changes from outside. An editor that saves atomically replaces the inode,
/// which kills a vnode watch, so every event re-arms the watch on whatever is at the path now.
final class FileWatcher {
    private let path: String
    private let queue = DispatchQueue.main
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private let handler: () -> Void
    private var stopped = false

    init(path: String, handler: @escaping () -> Void) {
        self.path = path
        self.handler = handler
        arm()
    }

    deinit { stop() }

    func stop() {
        stopped = true
        pending?.cancel()
        source?.cancel()
        source = nil
    }

    private func arm() {
        source?.cancel()
        source = nil
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            // The path is gone (deleted, or in the middle of a replace): try again shortly.
            retry()
            return
        }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend, .attrib], queue: queue)
        s.setEventHandler { [weak self] in self?.changed() }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
    }

    private func retry() {
        guard !stopped else { return }
        queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, !self.stopped, self.source == nil else { return }
            if FileManager.default.fileExists(atPath: self.path) {
                self.arm()
                self.handler()
            } else {
                self.retry()
            }
        }
    }

    private func changed() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped else { return }
            self.arm()
            self.handler()
        }
        pending = w
        queue.asyncAfter(deadline: .now() + 0.15, execute: w)
    }
}
