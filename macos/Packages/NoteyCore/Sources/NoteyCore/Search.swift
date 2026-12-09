import Foundation

public struct SearchQuery: Equatable, Sendable {
    public var pattern: String
    public var regex: Bool
    public var caseSensitive: Bool
    public var wholeWord: Bool

    public init(pattern: String, regex: Bool = false, caseSensitive: Bool = false, wholeWord: Bool = false) {
        self.pattern = pattern
        self.regex = regex
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
    }
}

/// Find and replace on the ICU regex engine (`NSRegularExpression`). The Linux app uses PCRE2;
/// the flavours differ in details (see spec/contracts), so this is recorded as approximate.
public enum Search {
    /// The regular expression source equivalent to the query. Whole-word wraps in `\b`.
    public static func regexSource(_ q: SearchQuery) -> String {
        let body = q.regex ? q.pattern : NSRegularExpression.escapedPattern(for: q.pattern)
        if q.wholeWord && q.regex { return "\\b(?:\(body))\\b" }
        if q.wholeWord { return "\\b\(body)\\b" }
        return body
    }

    /// Compiles the query. `^` and `$` match at line boundaries and `.` does not match a newline,
    /// as in the Linux app. Throws the engine's error for an invalid pattern.
    public static func compile(_ q: SearchQuery) throws -> NSRegularExpression {
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if !q.caseSensitive { options.insert(.caseInsensitive) }
        return try NSRegularExpression(pattern: regexSource(q), options: options)
    }

    /// The message for an invalid pattern, or nil when it compiles.
    public static func validate(_ q: SearchQuery) -> String? {
        guard !q.pattern.isEmpty else { return nil }
        do { _ = try compile(q) } catch { return describe(error) }
        return nil
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if let r = ns.userInfo[NSLocalizedFailureReasonErrorKey] as? String { return r }
        return ns.localizedDescription
    }

    /// Every match of the query in `text` within `range` (the whole text when nil), in order.
    public static func matches(in text: String, _ q: SearchQuery, range: NSRange? = nil) throws -> [NSRange] {
        guard !q.pattern.isEmpty else { return [] }
        let re = try compile(q)
        let ns = text as NSString
        return re.matches(in: text, options: [], range: range ?? NSRange(location: 0, length: ns.length)).map(\.range)
    }

    /// The replacement for one match. Plain mode is literal. Regex mode understands `\0`...`\9`,
    /// `\n`, `\t`, `\\`, and the `$0`...`$9`, `${N}`, `$$` forms.
    public static func expand(_ template: String, for match: NSTextCheckingResult, in text: NSString, regex: Bool) -> String {
        guard regex else { return template }
        let t = Array(template.unicodeScalars)
        var out = String.UnicodeScalarView()
        func group(_ n: Int) {
            guard n < match.numberOfRanges else { return }
            let r = match.range(at: n)
            if r.location != NSNotFound { out.append(contentsOf: text.substring(with: r).unicodeScalars) }
        }
        var i = 0
        while i < t.count {
            let c = t[i]
            if c == "\\" {
                guard i + 1 < t.count else {
                    out.append("\\")
                    i += 1
                    continue
                }
                let n = t[i + 1]
                switch n {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                case "0"..."9": group(Int(n.value - 0x30))
                default:
                    out.append("\\")
                    out.append(n)
                }
                i += 2
            } else if c == "$" {
                if i + 1 < t.count, t[i + 1] == "$" {
                    out.append("$")
                    i += 2
                } else if i + 1 < t.count, ("0"..."9").contains(t[i + 1]) {
                    group(Int(t[i + 1].value - 0x30))
                    i += 2
                } else if i + 1 < t.count, t[i + 1] == "{",
                          let close = t[(i + 2)...].firstIndex(of: "}"), close > i + 2,
                          t[(i + 2)..<close].allSatisfy({ ("0"..."9").contains($0) }) {
                    let digits = String(String.UnicodeScalarView(t[(i + 2)..<close]))
                    group(Int(digits) ?? Int.max)
                    i = close + 1
                } else {
                    out.append("$")
                    i += 1
                }
            } else {
                out.append(c)
                i += 1
            }
        }
        return String(out)
    }

    public struct ReplaceResult: Equatable, Sendable {
        public var text: String
        public var count: Int
    }

    /// Replaces every match within `range` (default: all) and reports how many there were.
    public static func replaceAll(in text: String, _ q: SearchQuery, with template: String, range: NSRange? = nil) throws -> ReplaceResult {
        guard !q.pattern.isEmpty else { return ReplaceResult(text: text, count: 0) }
        let re = try compile(q)
        let ns = text as NSString
        let scope = range ?? NSRange(location: 0, length: ns.length)
        let found = re.matches(in: text, options: [], range: scope)
        guard !found.isEmpty else { return ReplaceResult(text: text, count: 0) }
        var out = ""
        var cursor = 0
        for m in found {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            out += expand(template, for: m, in: ns, regex: q.regex)
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        return ReplaceResult(text: out, count: found.count)
    }
}
