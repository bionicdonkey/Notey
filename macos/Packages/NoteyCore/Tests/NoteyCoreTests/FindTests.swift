import XCTest
@testable import NoteyCore

final class FindTests: XCTestCase {
    func testHistoryIsNewestFirstDeduplicatedAndCapped() {
        var h = SearchHistory()
        h.add("a"); h.add("b"); h.add("a"); h.add("")
        XCTAssertEqual(h.items, ["a", "b"])
        for i in 0..<30 { h.add("q\(i)") }
        XCTAssertEqual(h.items.count, SearchHistory.limit)
        XCTAssertEqual(h.items.first, "q29")
        XCTAssertEqual(SearchHistory(["x", "y", "x"]).items, ["x", "y"])
    }

    func testHitsCarryLineAndPreview() {
        let text = "alpha\n    beta foo\ngamma\nfoo foo\n"
        let ranges = try! Search.matches(in: text, SearchQuery(pattern: "foo"))
        let hits = Search.hits(in: text, ranges: ranges)
        XCTAssertEqual(hits.map(\.line), [1, 3, 3])
        XCTAssertEqual(hits[0].preview, "beta foo")
        XCTAssertEqual((hits[0].preview as NSString).substring(with: hits[0].previewRange), "foo")
        XCTAssertEqual(hits[2].preview, "foo foo")
        XCTAssertEqual((hits[2].preview as NSString).substring(with: hits[2].previewRange), "foo")
        XCTAssertEqual(hits[2].previewRange.location, 4)
    }

    func testLongLinesAreCutAroundTheMatch() {
        let text = String(repeating: "x", count: 500) + "NEEDLE" + String(repeating: "y", count: 500)
        let hits = Search.hits(in: text, ranges: try! Search.matches(in: text, SearchQuery(pattern: "NEEDLE")))
        XCTAssertLessThan(hits[0].preview.utf16.count, 200)
        XCTAssertEqual((hits[0].preview as NSString).substring(with: hits[0].previewRange), "NEEDLE")
    }

    func testHitLimit() {
        let text = String(repeating: "a\n", count: 100)
        let r = try! Search.matches(in: text, SearchQuery(pattern: "a"))
        XCTAssertEqual(Search.hits(in: text, ranges: r, limit: 10).count, 10)
    }

    func testFindNextWrapsAndReportsIt() throws {
        let text = "one two one two"
        let q = SearchQuery(pattern: "two")
        var f = try XCTUnwrap(Search.find(in: text, q, from: 0))
        XCTAssertEqual(f.match.range, NSRange(location: 4, length: 3)); XCTAssertFalse(f.wrapped)
        f = try XCTUnwrap(Search.find(in: text, q, from: 7))
        XCTAssertEqual(f.match.range, NSRange(location: 12, length: 3)); XCTAssertFalse(f.wrapped)
        f = try XCTUnwrap(Search.find(in: text, q, from: 15))
        XCTAssertEqual(f.match.range.location, 4); XCTAssertTrue(f.wrapped)
        XCTAssertNil(try Search.find(in: text, SearchQuery(pattern: "zzz"), from: 0))
    }

    func testFindPreviousWraps() throws {
        let text = "one two one two"
        let q = SearchQuery(pattern: "one")
        var f = try XCTUnwrap(Search.find(in: text, q, from: 12, backwards: true))
        XCTAssertEqual(f.match.range.location, 8); XCTAssertFalse(f.wrapped)
        f = try XCTUnwrap(Search.find(in: text, q, from: 0, backwards: true))
        XCTAssertEqual(f.match.range.location, 8); XCTAssertTrue(f.wrapped)
    }

    func testScopeLimitsFindAndWrapsInsideIt() throws {
        let text = "ab ab ab ab"
        let scope = NSRange(location: 3, length: 5)  // the middle two
        let q = SearchQuery(pattern: "ab")
        var f = try XCTUnwrap(Search.find(in: text, q, from: 3, scope: scope))
        XCTAssertEqual(f.match.range.location, 3)
        f = try XCTUnwrap(Search.find(in: text, q, from: 6, scope: scope))
        XCTAssertEqual(f.match.range.location, 6)
        f = try XCTUnwrap(Search.find(in: text, q, from: 8, scope: scope))
        XCTAssertEqual(f.match.range.location, 3); XCTAssertTrue(f.wrapped)
    }

    func testEmptyMatchesDoNotStall() throws {
        let q = SearchQuery(pattern: "^", regex: true)
        let text = "a\nb\nc"
        var from = 0
        var seen = [Int]()
        for i in 0..<6 {
            guard let f = try Search.find(in: text, q, from: from, skippingEmptyAtStart: i > 0) else { break }
            seen.append(f.match.range.location)
            from = f.match.range.location
            if f.wrapped { break }
        }
        XCTAssertEqual(Array(seen.prefix(3)), [0, 2, 4])
    }

    func testInvalidRegexThrows() {
        XCTAssertThrowsError(try Search.find(in: "x", SearchQuery(pattern: "(", regex: true), from: 0))
    }

    func testMinimalEditReproducesTheNewText() {
        let cases = [("hello world", "hello brave world"), ("aaa", "aaa"), ("", "x"), ("x", ""), ("a😀b", "a😁b"), ("one two", "1 two"), ("abcabc", "abc")]
        for (old, new) in cases {
            let e = Search.minimalEdit(from: old, to: new)
            let result = (old as NSString).replacingCharacters(in: e.range, with: e.replacement)
            XCTAssertEqual(result, new, "\(old) -> \(new)")
        }
        let e = Search.minimalEdit(from: "same", to: "same")
        XCTAssertEqual(e.range.length, 0); XCTAssertEqual(e.replacement, "")
    }

    func testReplaceAllWithMinimalEditMatchesReplaceAll() throws {
        let text = "foo bar foo\nbaz foo"
        let r = try Search.replaceAll(in: text, SearchQuery(pattern: "foo"), with: "quux")
        let e = Search.minimalEdit(from: text, to: r.text)
        XCTAssertEqual((text as NSString).replacingCharacters(in: e.range, with: e.replacement), r.text)
        XCTAssertEqual(r.count, 3)
    }
}
