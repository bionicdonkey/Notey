import Foundation

/// Where each line of a text starts, in UTF-16 offsets (what NSTextView uses). Lines are
/// 0-based here; the editor shows them 1-based.
public struct LineIndex: Equatable, Sendable {
    public private(set) var starts: [Int]
    public private(set) var length: Int

    public init(_ text: NSString) {
        var s = [0]
        let n = text.length
        var buffer = [unichar](repeating: 0, count: min(n, 1 << 16))
        var i = 0
        while i < n {
            let chunk = min(buffer.count, n - i)
            text.getCharacters(&buffer, range: NSRange(location: i, length: chunk))
            for j in 0..<chunk where buffer[j] == 0x0A { s.append(i + j + 1) }
            i += chunk
        }
        starts = s
        length = n
    }

    public init(_ text: String) { self.init(text as NSString) }

    public var lineCount: Int { starts.count }

    /// The line holding a UTF-16 offset; an offset at the very end is on the last line.
    public func line(forOffset offset: Int) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    public func lineStart(_ line: Int) -> Int { starts[min(max(line, 0), starts.count - 1)] }

    /// The line's range without its newline.
    public func lineRange(_ line: Int) -> NSRange {
        let l = min(max(line, 0), starts.count - 1)
        let s = starts[l]
        let e = l + 1 < starts.count ? starts[l + 1] - 1 : length
        return NSRange(location: s, length: e - s)
    }

    /// Offset of (line, column) with the column counted in UTF-16 units and clamped to the line.
    public func offset(line: Int, column: Int) -> Int {
        let r = lineRange(line)
        return r.location + min(max(column, 0), r.length)
    }
}
