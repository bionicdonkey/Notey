import Foundation

public enum LineEnding: String, Codable, Equatable, Sendable {
    case lf, crlf, cr

    public var string: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }

    public var label: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }
}

public struct DetectedLineEnding: Equatable, Sendable {
    public var dominant: LineEnding
    public var mixed: Bool
}

public enum LineEndings {
    /// Counts each style. Ties and text without any line break fall back to LF.
    /// Works on UTF-8 bytes: Swift treats "\r\n" as one Character, which would hide the pair.
    public static func detect(_ text: String) -> DetectedLineEnding {
        var lf = 0, crlf = 0, cr = 0
        let bytes = Array(text.utf8)
        var i = 0
        while i < bytes.count {
            switch bytes[i] {
            case 0x0D where i + 1 < bytes.count && bytes[i + 1] == 0x0A:
                crlf += 1
                i += 1
            case 0x0D: cr += 1
            case 0x0A: lf += 1
            default: break
            }
            i += 1
        }
        let styles = [lf, crlf, cr].filter { $0 > 0 }.count
        let dominant: LineEnding
        if crlf > lf && crlf >= cr {
            dominant = .crlf
        } else if cr > lf && cr > crlf {
            dominant = .cr
        } else {
            dominant = .lf
        }
        return DetectedLineEnding(dominant: dominant, mixed: styles > 1)
    }

    /// Rewrites every line break as `\n`.
    public static func normalize(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.contains(0x0D) else { return text }
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var previousWasCR = false
        for b in bytes {
            if b == 0x0D {
                out.append(0x0A)
                previousWasCR = true
            } else {
                if !(b == 0x0A && previousWasCR) { out.append(b) }
                previousWasCR = false
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Expects `\n`-only text and rewrites the breaks in the target style.
    public static func apply(_ text: String, _ ending: LineEnding) -> String {
        if ending == .lf { return text }
        let replacement = Array(ending.string.utf8)
        var out = [UInt8]()
        out.reserveCapacity(text.utf8.count + text.utf8.count / 16)
        for b in text.utf8 {
            if b == 0x0A { out.append(contentsOf: replacement) } else { out.append(b) }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

extension String {
    /// Splits on "\n" exactly, by Unicode scalar, so a line that ends in "\r" or starts with a
    /// combining mark is never merged with its neighbour the way Character-based splitting would.
    var noteyLines: [String] {
        unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
    }
}
