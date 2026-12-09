import Foundation

public enum IndentStyle: Equatable, Sendable {
    case tabs
    case spaces(Int)

    public var unit: String {
        switch self {
        case .tabs: return "\t"
        case .spaces(let n): return String(repeating: " ", count: max(n, 1))
        }
    }
}

public struct SortOptions: Sendable {
    public var descending = false
    public var caseInsensitive = false
    public var numeric = false
    public init(descending: Bool = false, caseInsensitive: Bool = false, numeric: Bool = false) {
        self.descending = descending
        self.caseInsensitive = caseInsensitive
        self.numeric = numeric
    }
}

/// Pure transforms on `\n`-normalised text. Every function is a string in, string out, so the
/// editor applies each result as one undo step.
public enum TextOps {
    static func isSpace(_ s: Unicode.Scalar) -> Bool { s.properties.isWhitespace }

    public static func trimStart(_ s: String) -> String {
        var v = Substring(s).unicodeScalars
        while let f = v.first, isSpace(f) { v.removeFirst() }
        return String(v)
    }

    public static func trimEnd(_ s: String) -> String {
        var v = Substring(s).unicodeScalars
        while let l = v.last, isSpace(l) { v.removeLast() }
        return String(v)
    }

    public static func isBlank(_ s: String) -> Bool { s.unicodeScalars.allSatisfy(isSpace) }

    /// Orders by UTF-8 bytes, which is Unicode scalar order (what the Linux app compares).
    static func bytesLess(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

    static func naturalCompare(_ a: String, _ b: String) -> Int {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        var i = 0, j = 0
        func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 0x30 && s.value <= 0x39 }
        while true {
            if i == x.count && j == y.count { return 0 }
            if i == x.count { return -1 }
            if j == y.count { return 1 }
            if isDigit(x[i]) && isDigit(y[j]) {
                var da = "", db = ""
                while i < x.count, isDigit(x[i]) { da.unicodeScalars.append(x[i]); i += 1 }
                while j < y.count, isDigit(y[j]) { db.unicodeScalars.append(y[j]); j += 1 }
                let ta = String(da.drop { $0 == "0" }), tb = String(db.drop { $0 == "0" })
                if ta.count != tb.count { return ta.count < tb.count ? -1 : 1 }
                if ta != tb { return ta < tb ? -1 : 1 }
            } else {
                if x[i] != y[j] { return x[i].value < y[j].value ? -1 : 1 }
                i += 1
                j += 1
            }
        }
    }

    public static func sortLines(_ text: String, _ o: SortOptions = SortOptions()) -> String {
        let lines = text.noteyLines
        let keyed = lines.enumerated().map { (i: $0.offset, line: $0.element, key: o.caseInsensitive ? $0.element.lowercased() : $0.element) }
        let sorted = keyed.sorted { l, r in
            var c: Int
            if o.numeric {
                c = naturalCompare(l.key, r.key)
            } else {
                c = l.key.utf8.elementsEqual(r.key.utf8) ? 0 : (bytesLess(l.key, r.key) ? -1 : 1)
            }
            if o.descending { c = -c }
            return c != 0 ? c < 0 : l.i < r.i
        }
        return sorted.map(\.line).joined(separator: "\n")
    }

    public static func dedupeLines(_ text: String) -> String {
        var seen = Set<[UInt8]>()
        return text.noteyLines.filter { seen.insert(Array($0.utf8)).inserted }.joined(separator: "\n")
    }

    public static func removeBlankLines(_ text: String) -> String {
        text.noteyLines.filter { !isBlank($0) }.joined(separator: "\n")
    }

    public static func reverseLines(_ text: String) -> String { text.noteyLines.reversed().joined(separator: "\n") }
    public static func trimTrailing(_ text: String) -> String { text.noteyLines.map(trimEnd).joined(separator: "\n") }
    public static func trimLeading(_ text: String) -> String { text.noteyLines.map(trimStart).joined(separator: "\n") }

    public static func joinLines(_ text: String) -> String {
        var out = ""
        for line in text.noteyLines {
            let part = trimStart(line)
            if part.isEmpty { continue }
            if !out.isEmpty { out = trimEnd(out) + " " }
            out += part
        }
        return out
    }

    public static func duplicateLines(_ text: String) -> String { text + "\n" + text }

    public static func toUpper(_ text: String) -> String { text.uppercased() }
    public static func toLower(_ text: String) -> String { text.lowercased() }

    static func isAlphanumeric(_ s: Unicode.Scalar) -> Bool { s.properties.isAlphabetic || s.properties.numericType != nil }

    public static func toTitle(_ text: String) -> String {
        var out = ""
        var start = true
        for s in text.unicodeScalars {
            if isAlphanumeric(s) || (s == "'" && !start) {
                out += start ? String(s).uppercased() : String(s).lowercased()
                start = false
            } else {
                out.unicodeScalars.append(s)
                start = true
            }
        }
        return out
    }

    public static func swapCase(_ text: String) -> String {
        var out = ""
        for s in text.unicodeScalars {
            if s.properties.isUppercase {
                out += String(s).lowercased()
            } else if s.properties.isLowercase {
                out += String(s).uppercased()
            } else {
                out.unicodeScalars.append(s)
            }
        }
        return out
    }

    public static func indent(_ text: String, _ style: IndentStyle) -> String {
        let unit = style.unit
        return text.noteyLines.map { isBlank($0) ? $0 : unit + $0 }.joined(separator: "\n")
    }

    public static func unindent(_ text: String, width: Int) -> String {
        text.noteyLines.map { l -> String in
            if l.hasPrefix("\t") { return String(l.unicodeScalars.dropFirst()) }
            var v = Substring(l).unicodeScalars
            var n = 0
            while n < max(width, 1), let f = v.first, f == " " {
                v.removeFirst()
                n += 1
            }
            return String(v)
        }.joined(separator: "\n")
    }

    /// Moves lines `start...end` (0-based, inclusive) one place up or down. False at the edges.
    public static func moveLines(_ lines: inout [String], start: Int, end: Int, up: Bool) -> Bool {
        guard start <= end, end < lines.count, start >= 0 else { return false }
        if up {
            guard start > 0 else { return false }
            let moved = lines.remove(at: start - 1)
            lines.insert(moved, at: end)
        } else {
            guard end + 1 < lines.count else { return false }
            let moved = lines.remove(at: end + 1)
            lines.insert(moved, at: start)
        }
        return true
    }

    /// Tabs or 2/4/8 spaces, from the first 200 indented lines. Nil when nothing is indented.
    public static func detectIndent(_ text: String) -> IndentStyle? {
        var tabs = 0, spaces = 0, seen = 0, prev = 0
        var widths = [Int](repeating: 0, count: 9)
        for line in text.noteyLines {
            let l = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if isBlank(l) { continue }
            if l.hasPrefix("\t") {
                tabs += 1
            } else if l.hasPrefix(" ") {
                let n = l.unicodeScalars.prefix { $0 == " " }.count
                spaces += 1
                let diff = abs(n - prev)
                if (1...8).contains(diff) { widths[diff] += 1 }
                prev = n
            } else {
                prev = 0
                continue
            }
            seen += 1
            if seen >= 200 { break }
        }
        if tabs == 0 && spaces == 0 { return nil }
        if tabs > spaces { return .tabs }
        // Rust's max_by_key keeps the last of equal maxima; keep that tie-break.
        var best = 4, bestScore = Int.min
        for w in [2, 4, 8] {
            let score = widths[w] + (w == 4 ? 1 : 0)
            if score >= bestScore {
                best = w
                bestScore = score
            }
        }
        return .spaces(best)
    }
}
