import Foundation

/// Size limits from the spec (§3.6). Constants live here so settings can override them.
public struct SizeLimits: Sendable {
    public var noHighlight: UInt64 = 5 << 20
    public var confirm: UInt64 = 50 << 20
    public var refuse: UInt64 = 200 << 20
    public init() {}

    public enum Tier: Equatable, Sendable {
        case normal
        /// Highlighting, minimap and current-line highlight off.
        case large
        /// As `large`, after an "Open anyway?" confirmation; match counting off.
        case veryLarge
        case refuse
    }

    public func classify(_ size: UInt64) -> Tier {
        if size > refuse { return .refuse }
        if size > confirm { return .veryLarge }
        if size > noHighlight { return .large }
        return .normal
    }
}

public struct LoadedFile: Sendable {
    public var decoded: Decoded
    public var disk: DiskState
    public var readOnly: Bool
    public var binary: Bool
}

public enum FileIO {
    /// A NUL byte near the start that is not explained by UTF-16/32.
    public static func looksBinary(_ bytes: [UInt8]) -> Bool {
        let head = Array(bytes.prefix(8192))
        guard head.contains(0) else { return false }
        switch Encodings.decode(head).encoding {
        case .utf16LE, .utf16BE, .utf32LE, .utf32BE: return false
        default: return true
        }
    }

    /// Whether the current user may write the file (a root-owned 0644 file is not writable).
    public static func canWrite(_ path: String) -> Bool { access(path, W_OK) == 0 }

    public static func diskState(of path: String, bytes: [UInt8]? = nil) throws -> DiskState {
        var st = stat()
        guard stat(path, &st) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let ns = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        let data = try bytes ?? [UInt8](Data(contentsOf: URL(fileURLWithPath: path)))
        return DiskState(mtimeNs: ns, size: UInt64(st.st_size), sha256: SessionTools.sha256Hex(data))
    }

    /// Reads and decodes a file. `forced` re-reads with a user-chosen encoding.
    public static func read(_ path: String, forced: TextEncoding? = nil) throws -> LoadedFile {
        let bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
        let disk = try diskState(of: path, bytes: bytes)
        let binary = looksBinary(bytes)
        return LoadedFile(decoded: Encodings.decode(bytes, forced: forced), disk: disk,
                          readOnly: !canWrite(path) || binary, binary: binary)
    }

    /// Writes `bytes` to a sibling temp file, fsyncs, and renames it over `path`, so a crash leaves
    /// either the old or the new content, never a mix. `mode` is applied to the new file; pass the
    /// existing file's mode to preserve it.
    public static func atomicWrite(_ path: String, _ bytes: [UInt8], mode: mode_t?) throws {
        let url = URL(fileURLWithPath: path)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).notey-tmp").path
        let fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, mode ?? 0o644)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var failure: Int32 = 0
        defer { if failure != 0 { unlink(tmp) } }
        if let mode, fchmod(fd, mode) != 0 { failure = errno }
        if failure == 0 {
            var offset = 0
            bytes.withUnsafeBytes { buf in
                while offset < bytes.count {
                    let n = write(fd, buf.baseAddress! + offset, bytes.count - offset)
                    if n < 0 {
                        if errno == EINTR { continue }
                        failure = errno
                        return
                    }
                    offset += n
                }
            }
        }
        // F_FULLFSYNC asks the drive to flush its cache too; plain fsync on macOS does not.
        if failure == 0, fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 { failure = errno }
        close(fd)
        if failure == 0, rename(tmp, path) != 0 { failure = errno }
        if failure != 0 { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
    }

    /// Encodes and writes atomically, keeping the target's permissions. A symlink is followed so
    /// the link survives. When the directory does not allow a temp file but the file itself is
    /// writable, the file is rewritten in place. Callers run `Encodings.checkConvertible` first
    /// when they want to warn about lossy output.
    @discardableResult
    public static func save(_ path: String, text: String, encoding: TextEncoding, bom: Bool, ending: LineEnding) throws -> DiskState {
        let encoded = Encodings.encode(text, encoding, bom: bom, ending: ending)
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var st = stat()
        let mode: mode_t? = stat(target, &st) == 0 ? st.st_mode & 0o7777 : nil
        do {
            try atomicWrite(target, encoded.bytes, mode: mode)
        } catch let e as POSIXError where e.code == .EACCES && FileManager.default.fileExists(atPath: target) && canWrite(target) {
            try Data(encoded.bytes).write(to: URL(fileURLWithPath: target))
        }
        return try diskState(of: target, bytes: encoded.bytes)
    }
}
