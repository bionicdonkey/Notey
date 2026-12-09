import Foundation

/// The last queries (or replacements), newest first, without duplicates (spec §8.9).
public struct SearchHistory: Equatable, Sendable {
    public static let limit = 20
    public private(set) var items: [String]

    public init(_ items: [String] = []) {
        self.items = []
        for i in items.reversed() { add(i) }
    }

    public mutating func add(_ s: String) {
        guard !s.isEmpty else { return }
        items.removeAll { $0 == s }
        items.insert(s, at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
    }

    public mutating func clear() { items = [] }
}

/// One match shown in the all-tabs list: where it is, its line, and the line text around it.
public struct SearchHit: Equatable, Sendable {
    public var range: NSRange
    public var line: Int  // 0-based
    public var preview: String
    public var previewRange: NSRange  // the match inside `preview`
}

extension Search {
    /// The hits for `ranges` (matches of one text), with a one-line preview each. Long lines are
    /// cut around the match so the list stays readable. At most `limit` hits are returned.
    public static func hits(in text: String, ranges: [NSRange], limit: Int = 5000, context: Int = 80) -> [SearchHit] {
        let ns = text as NSString
        let index = LineIndex(ns)
        var out = [SearchHit]()
        for r in ranges.prefix(limit) {
            let line = index.line(forOffset: r.location)
            var lr = index.lineRange(line)
            // lineRange may include the line break; the preview never does.
            while lr.length > 0, [0x0A, 0x0D].contains(ns.character(at: NSMaxRange(lr) - 1)) { lr.length -= 1 }
            var start = lr.location, end = NSMaxRange(lr)
            let matchEnd = min(NSMaxRange(r), end)
            if r.location - start > context { start = r.location - context }
            if end - matchEnd > context { end = matchEnd + context }
            start = min(max(start, lr.location), r.location)
            // Do not cut a surrogate pair.
            if start > 0, start < ns.length, UTF16.isTrailSurrogate(ns.character(at: start)) { start -= 1 }
            if end < ns.length, end > 0, UTF16.isLeadSurrogate(ns.character(at: end - 1)) { end += 1 }
            end = min(max(end, matchEnd), ns.length)
            var preview = ns.substring(with: NSRange(location: start, length: end - start))
            var inner = NSRange(location: r.location - start, length: matchEnd - r.location)
            // Leading whitespace is noise in a list; trim it and shift the match with it.
            let lead = preview.prefix { $0 == " " || $0 == "\t" }.utf16.count
            if lead > 0, lead <= inner.location {
                preview = String(preview.dropFirst(preview.prefix { $0 == " " || $0 == "\t" }.count))
                inner.location -= lead
            }
            out.append(SearchHit(range: r, line: line, preview: preview, previewRange: inner))
        }
        return out
    }

    public struct Found {
        public var match: NSTextCheckingResult
        public var wrapped: Bool
    }

    /// The next match at or after `from` (or the previous one before it) inside `scope`,
    /// wrapping around when there is none. nil when the query matches nothing in scope.
    public static func find(in text: String, _ q: SearchQuery, from: Int, backwards: Bool = false, scope: NSRange? = nil, skippingEmptyAtStart: Bool = false) throws -> Found? {
        guard !q.pattern.isEmpty else { return nil }
        let re = try compile(q)
        // Stepping through the text must not make `^` match at every step: keep real anchors.
        let bounds: NSRegularExpression.MatchingOptions = [.withoutAnchoringBounds, .withTransparentBounds]
        let ns = text as NSString
        let all = scope ?? NSRange(location: 0, length: ns.length)
        let from = min(max(from, all.location), NSMaxRange(all))
        func range(_ a: Int, _ b: Int) -> NSRange { NSRange(location: a, length: max(b - a, 0)) }
        if backwards {
            if let m = re.matches(in: text, options: bounds, range: range(all.location, from)).last { return Found(match: m, wrapped: false) }
            if let m = re.matches(in: text, options: bounds, range: all).last { return Found(match: m, wrapped: true) }
            return nil
        }
        var start = from
        while true {
            if let m = re.firstMatch(in: text, options: bounds, range: range(start, NSMaxRange(all))) {
                // `skippingEmptyAtStart`: the caller stands on an empty match; step past it.
                if skippingEmptyAtStart, m.range.length == 0, m.range.location == from, start == from, from < NSMaxRange(all) { start = from + 1; continue }
                return Found(match: m, wrapped: false)
            }
            break
        }
        if let m = re.firstMatch(in: text, options: bounds, range: all) { return Found(match: m, wrapped: true) }
        return nil
    }

    /// The smallest single edit turning `old` into `new`: the range of `old` to replace and what to
    /// put there. Replace All applies this, so it is one undo step that leaves the rest of the
    /// document (and the view's scroll position) alone.
    public static func minimalEdit(from old: String, to new: String) -> (range: NSRange, replacement: String) {
        let a = Array(old.utf16), b = Array(new.utf16)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        // Never split a surrogate pair.
        if p > 0, p < a.count, UTF16.isTrailSurrogate(a[p]) { p -= 1 }
        if s > 0, a.count - s > 0, UTF16.isTrailSurrogate(a[a.count - s]) { s -= 1 }
        let replacement = String(decoding: b[p..<(b.count - s)], as: UTF16.self)
        return (NSRange(location: p, length: a.count - s - p), replacement)
    }
}
