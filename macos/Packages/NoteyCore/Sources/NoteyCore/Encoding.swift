import Foundation

/// A text encoding Notey can read and write. Unicode forms are coded by hand (as the Linux app
/// does); the legacy single- and multi-byte encodings go through Foundation's converters, which
/// are close to, but not identical with, the WHATWG tables the Linux app uses.
public enum TextEncoding: Hashable, Sendable {
    case utf8, utf16LE, utf16BE, utf32LE, utf32BE
    /// A name from `TextEncoding.legacyNames`.
    case legacy(String)

    /// Legacy encodings offered in menus, in display order (the same list and spelling as Linux).
    public static let legacyNames: [String] = [
        "windows-1250", "windows-1251", "windows-1252", "windows-1253", "windows-1254",
        "windows-1255", "windows-1256", "windows-1257", "windows-1258", "windows-874",
        "ISO-8859-2", "ISO-8859-3", "ISO-8859-4", "ISO-8859-5", "ISO-8859-6", "ISO-8859-7",
        "ISO-8859-8", "ISO-8859-10", "ISO-8859-13", "ISO-8859-14", "ISO-8859-15", "ISO-8859-16",
        "KOI8-R", "KOI8-U", "IBM866", "macintosh", "GBK", "gb18030", "Big5", "EUC-JP",
        "Shift_JIS", "EUC-KR",
    ]

    public var isUnicode: Bool {
        if case .legacy = self { return false }
        return true
    }

    /// Stable identifier used in the session and settings files.
    public var name: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf16LE: return "UTF-16LE"
        case .utf16BE: return "UTF-16BE"
        case .utf32LE: return "UTF-32LE"
        case .utf32BE: return "UTF-32BE"
        case .legacy(let n): return n
        }
    }

    public init?(name: String) {
        switch name {
        case "UTF-8": self = .utf8
        case "UTF-16LE": self = .utf16LE
        case "UTF-16BE": self = .utf16BE
        case "UTF-32LE": self = .utf32LE
        case "UTF-32BE": self = .utf32BE
        default:
            guard let canonical = TextEncoding.legacyNames.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }),
                  TextEncoding.foundationEncoding(canonical) != nil
            else { return nil }
            self = .legacy(canonical)
        }
    }

    /// Encodings that can actually be used on this machine, in menu order.
    public static var all: [TextEncoding] {
        var v: [TextEncoding] = [.utf8, .utf16LE, .utf16BE, .utf32LE, .utf32BE]
        v.append(contentsOf: legacyNames.compactMap { TextEncoding(name: $0) })
        return v
    }

    /// Human readable label for menus and the status bar.
    public var label: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .utf32LE: return "UTF-32 LE"
        case .utf32BE: return "UTF-32 BE"
        case .legacy(let n): return n
        }
    }

    static func foundationEncoding(_ name: String) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        let ns = CFStringConvertEncodingToNSStringEncoding(cf)
        guard ns != UInt(kCFStringEncodingInvalidId) else { return nil }
        return String.Encoding(rawValue: ns)
    }
}

public enum Confidence: Sendable { case certain, guessed }

public struct Decoded: Sendable {
    /// Always `\n`-normalised.
    public var text: String
    public var encoding: TextEncoding
    public var bom: Bool
    public var confidence: Confidence
    /// Some bytes were invalid for the encoding and were replaced with U+FFFD.
    public var hadErrors: Bool
    public var lineEnding: LineEnding
    public var mixedEndings: Bool
}

public struct Unmappable: Equatable, Sendable {
    /// 1-based.
    public var line: Int
    /// 1-based, in characters (Unicode scalars).
    public var column: Int
    public var ch: Unicode.Scalar
}

public struct Encoded: Sendable {
    public var bytes: [UInt8]
    /// Characters the encoding cannot represent; each was written as `?`. Empty for a lossless conversion.
    public var unmappable: [Unmappable]
}

public enum Encodings {
    static let sniffLength = 64 * 1024
    static let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]

    static func bom(_ e: TextEncoding) -> [UInt8] {
        switch e {
        case .utf8: return utf8BOM
        case .utf16LE: return [0xFF, 0xFE]
        case .utf16BE: return [0xFE, 0xFF]
        case .utf32LE: return [0xFF, 0xFE, 0x00, 0x00]
        case .utf32BE: return [0x00, 0x00, 0xFE, 0xFF]
        case .legacy: return []
        }
    }

    static func sniffBOM(_ b: [UInt8]) -> TextEncoding? {
        // UTF-32 LE starts with the UTF-16 LE mark, so it has to be tested first.
        for e in [TextEncoding.utf32LE, .utf32BE, .utf8, .utf16LE, .utf16BE] where b.starts(with: bom(e)) { return e }
        return nil
    }

    static func bomLength(_ e: TextEncoding, _ b: [UInt8]) -> Int {
        let m = bom(e)
        return !m.isEmpty && b.starts(with: m) ? m.count : 0
    }

    /// UTF-16 without a mark: text in mostly-ASCII scripts has a NUL in every other byte.
    static func sniffUTF16WithoutBOM(_ b: [UInt8]) -> TextEncoding? {
        let sample = b.prefix(8192)
        guard sample.count >= 4 else { return nil }
        var even = 0, odd = 0
        for (i, byte) in sample.enumerated() where byte == 0 {
            if i % 2 == 0 { even += 1 } else { odd += 1 }
        }
        let threshold = sample.count * 30 / 100
        if odd >= threshold && even * 10 < odd { return .utf16LE }
        if even >= threshold && odd * 10 < even { return .utf16BE }
        return nil
    }

    // MARK: decoding

    static func decodeUTF16(_ b: [UInt8], bigEndian: Bool) -> (String, Bool) {
        var units = [UInt16]()
        units.reserveCapacity(b.count / 2)
        var i = 0
        while i + 1 < b.count {
            units.append(bigEndian ? UInt16(b[i]) << 8 | UInt16(b[i + 1]) : UInt16(b[i + 1]) << 8 | UInt16(b[i]))
            i += 2
        }
        var hadErrors = b.count % 2 != 0
        var out = String.UnicodeScalarView()
        var it = units.makeIterator()
        var decoder = UTF16()
        loop: while true {
            switch decoder.decode(&it) {
            case .scalarValue(let s): out.append(s)
            case .error:
                hadErrors = true
                out.append("\u{FFFD}")
            case .emptyInput: break loop
            }
        }
        if b.count % 2 != 0 { out.append("\u{FFFD}") }
        return (String(out), hadErrors)
    }

    static func decodeUTF32(_ b: [UInt8], bigEndian: Bool) -> (String, Bool) {
        var hadErrors = b.count % 4 != 0
        var out = String.UnicodeScalarView()
        var i = 0
        while i + 3 < b.count {
            let v: UInt32 = bigEndian
                ? UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
                : UInt32(b[i + 3]) << 24 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 1]) << 8 | UInt32(b[i])
            if let s = Unicode.Scalar(v) {
                out.append(s)
            } else {
                hadErrors = true
                out.append("\u{FFFD}")
            }
            i += 4
        }
        if b.count % 4 != 0 { out.append("\u{FFFD}") }
        return (String(out), hadErrors)
    }

    static func decodeUTF8(_ b: [UInt8]) -> (String, Bool) {
        if let s = String(bytes: b, encoding: .utf8) { return (s, false) }
        return (String(decoding: b, as: UTF8.self), true)
    }

    /// Foundation refuses a whole buffer when any byte is invalid. Decode line by line (0x0A is
    /// never a trail byte in any offered encoding), and inside a failing line step byte by byte,
    /// writing U+FFFD for what no prefix of 1...4 bytes decodes.
    static func decodeLegacy(_ b: [UInt8], _ enc: String.Encoding) -> (String, Bool) {
        if let s = String(bytes: b, encoding: enc) { return (s, false) }
        var out = ""
        var hadErrors = false
        var start = 0
        while start <= b.count {
            let end = b[start...].firstIndex(of: 0x0A) ?? b.count
            let line = Array(b[start..<end])
            if line.isEmpty {
                // nothing
            } else if let s = String(bytes: line, encoding: enc) {
                out += s
            } else {
                hadErrors = true
                var i = 0
                while i < line.count {
                    var matched = false
                    for len in 1...min(4, line.count - i) {
                        if let s = String(bytes: line[i..<i + len], encoding: enc) {
                            out += s
                            i += len
                            matched = true
                            break
                        }
                    }
                    if !matched {
                        out += "\u{FFFD}"
                        i += 1
                    }
                }
            }
            if end < b.count { out += "\n" }
            start = end + 1
        }
        return (out, hadErrors)
    }

    static func decodeBody(_ b: [UInt8], _ e: TextEncoding) -> (String, Bool) {
        switch e {
        case .utf8: return decodeUTF8(b)
        case .utf16LE: return decodeUTF16(b, bigEndian: false)
        case .utf16BE: return decodeUTF16(b, bigEndian: true)
        case .utf32LE: return decodeUTF32(b, bigEndian: false)
        case .utf32BE: return decodeUTF32(b, bigEndian: true)
        case .legacy(let n):
            guard let enc = TextEncoding.foundationEncoding(n) else { return decodeUTF8(b) }
            return decodeLegacy(b, enc)
        }
    }

    static func finish(_ body: (String, Bool), _ e: TextEncoding, bom: Bool, _ c: Confidence) -> Decoded {
        let detected = LineEndings.detect(body.0)
        return Decoded(text: LineEndings.normalize(body.0), encoding: e, bom: bom, confidence: c,
                       hadErrors: body.1, lineEnding: detected.dominant, mixedEndings: detected.mixed)
    }

    /// Decodes `bytes`. With `forced` the caller's encoding is used as is (a matching byte order
    /// mark is still stripped and reported); otherwise it is detected: BOM, BOM-less UTF-16,
    /// valid UTF-8, then a statistical guess that falls back to Windows-1252.
    public static func decode(_ bytes: [UInt8], forced: TextEncoding? = nil) -> Decoded {
        if let e = forced {
            let skip = bomLength(e, bytes)
            return finish(decodeBody(Array(bytes[skip...]), e), e, bom: skip > 0, .certain)
        }
        if let e = sniffBOM(bytes) {
            let skip = bomLength(e, bytes)
            return finish(decodeBody(Array(bytes[skip...]), e), e, bom: true, .certain)
        }
        // NUL bytes are valid UTF-8, so BOM-less UTF-16 must be ruled in before the UTF-8 check.
        if let e = sniffUTF16WithoutBOM(bytes) {
            return finish(decodeBody(bytes, e), e, bom: false, .guessed)
        }
        if String(bytes: bytes, encoding: .utf8) != nil {
            return finish(decodeBody(bytes, .utf8), .utf8, bom: false, .certain)
        }
        let guess = LegacyDetector.guess(bytes)
        return finish(decodeBody(bytes, .legacy(guess)), .legacy(guess), bom: false, .guessed)
    }

    // MARK: encoding

    static func canEncode(_ s: Unicode.Scalar, _ enc: String.Encoding) -> Bool {
        String(Character(s)).data(using: enc, allowLossyConversion: false) != nil
    }

    /// Which characters of `text` (`\n`-normalised) the encoding cannot represent.
    public static func checkConvertible(_ text: String, _ e: TextEncoding, limit: Int = 10_000) -> [Unmappable] {
        guard case .legacy(let n) = e, let enc = TextEncoding.foundationEncoding(n) else { return [] }
        // One pass over the whole text; only a lossy result is worth locating character by character.
        if text.data(using: enc, allowLossyConversion: false) != nil { return [] }
        var out = [Unmappable]()
        var line = 1, column = 1
        for s in text.unicodeScalars {
            if s == "\n" {
                line += 1
                column = 1
                continue
            }
            if !s.isASCII && !canEncode(s, enc) {
                out.append(Unmappable(line: line, column: column, ch: s))
                if out.count >= limit { break }
            }
            column += 1
        }
        return out
    }

    /// Encodes `\n`-normalised `text`, applying the line ending and the byte order mark.
    public static func encode(_ text: String, _ e: TextEncoding, bom: Bool, ending: LineEnding) -> Encoded {
        let applied = LineEndings.apply(text, ending)
        var bytes = [UInt8]()
        var unmappable = [Unmappable]()
        switch e {
        case .utf8:
            if bom { bytes += utf8BOM }
            bytes += Array(applied.utf8)
        case .utf16LE, .utf16BE:
            let be = e == .utf16BE
            func put(_ u: UInt16) { bytes += be ? [UInt8(u >> 8), UInt8(u & 0xFF)] : [UInt8(u & 0xFF), UInt8(u >> 8)] }
            if bom { put(0xFEFF) }
            for u in applied.utf16 { put(u) }
        case .utf32LE, .utf32BE:
            let be = e == .utf32BE
            func put(_ u: UInt32) {
                let b = [UInt8(u >> 24), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
                bytes += be ? b : b.reversed()
            }
            if bom { put(0xFEFF) }
            for s in applied.unicodeScalars { put(s.value) }
        case .legacy(let n):
            guard let enc = TextEncoding.foundationEncoding(n) else { return Encoded(bytes: Array(applied.utf8), unmappable: []) }
            // Positions are computed on the unconverted text so they match what the user sees.
            unmappable = checkConvertible(LineEndings.normalize(applied), e)
            if let data = applied.data(using: enc, allowLossyConversion: false) {
                bytes = [UInt8](data)
            } else {
                // Per character so an unmappable one becomes exactly `?` and nothing else changes.
                for s in applied.unicodeScalars {
                    if let d = String(Character(s)).data(using: enc, allowLossyConversion: false) {
                        bytes += d
                    } else {
                        bytes.append(0x3F)
                    }
                }
            }
        }
        return Encoded(bytes: bytes, unmappable: unmappable)
    }
}

/// Picks a legacy encoding for bytes that are not valid UTF-8. The result is only ever a guess and
/// is shown as one. Foundation's own detector misreads CJK text and picks rare ISO encodings for
/// Western text, so this works in two steps:
///  1. East Asian multi-byte encodings must decode *strictly* (every byte pair valid) and the text
///     must be almost all kana, hangul or ideographs; the best script score wins.
///  2. Otherwise Foundation chooses among the common single-byte encodings only.
enum LegacyDetector {
    static let cjk = ["GBK", "Shift_JIS", "EUC-KR", "Big5", "EUC-JP", "gb18030"]
    static let singleByte = [
        "windows-1252", "windows-1251", "windows-1250", "windows-1253", "windows-1254", "windows-1255",
        "windows-1256", "windows-1257", "KOI8-R", "IBM866",
    ]  // the ISO-8859 pages stay selectable by hand; the Windows pages are supersets and win the guess

    /// A score for text decoded as one CJK encoding; nil when it does not look like that script.
    static func scriptScore(_ text: String, koreanOnly: Bool) -> Int? {
        var kana = 0, halfKana = 0, hangul = 0, ideo = 0, neutral = 0, other = 0
        for s in text.unicodeScalars where !s.isASCII {
            switch s.value {
            case 0x3040...0x30FF: kana += 1
            case 0xFF61...0xFF9F: halfKana += 1
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: hangul += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF: ideo += 1
            case 0x3000...0x303F, 0xFF00...0xFF60, 0xFFA0...0xFFEF: neutral += 1
            default: other += 1
            }
        }
        let total = kana + halfKana + hangul + ideo + neutral + other
        guard total > 0, Double(total - other) / Double(total) >= 0.95 else { return nil }
        // Korean text is hangul; Chinese text read as EUC-KR comes out as a mix with hanja.
        if koreanOnly && Double(hangul) / Double(total) < 0.8 { return nil }
        return kana * 3 + hangul * 3 + ideo - halfKana * 4
    }

    static func guess(_ bytes: [UInt8]) -> String {
        let full = bytes.count <= Encodings.sniffLength
        let head = Array(bytes.prefix(Encodings.sniffLength))
        // A cut in the middle of a multi-byte character fails a strict decode: shave it off.
        for shave in 0...(full ? 0 : 3) where head.count > shave {
            let sample = Array(head.dropLast(shave))
            var best: (name: String, score: Int)?
            for name in cjk {
                guard let enc = TextEncoding.foundationEncoding(name), let text = String(bytes: sample, encoding: enc),
                      let score = scriptScore(text, koreanOnly: name == "EUC-KR"), score > 0 else { continue }
                if best == nil || score > best!.score { best = (name, score) }
            }
            if let best { return best.name }
        }
        let candidates = singleByte.compactMap { n in TextEncoding.foundationEncoding(n).map { (n, $0) } }
        let suggested = candidates.map { NSNumber(value: $0.1.rawValue) }
        for shave in 0...(full ? 0 : 3) where head.count > shave {
            var converted: NSString?
            var lossy = ObjCBool(false)
            let raw = NSString.stringEncoding(
                for: Data(head.dropLast(shave)),
                encodingOptions: [
                    .suggestedEncodingsKey: suggested,
                    .useOnlySuggestedEncodingsKey: true,
                    .allowLossyKey: false,
                ],
                convertedString: &converted,
                usedLossyConversion: &lossy)
            if raw != 0, let hit = candidates.first(where: { $0.1.rawValue == raw }) { return hit.0 }
        }
        return "windows-1252"
    }
}
