import XCTest
@testable import NoteyCore

final class LineEndingTests: XCTestCase {
    func testDetectsEachStyle() {
        XCTAssertEqual(LineEndings.detect("a\nb\n").dominant, .lf)
        XCTAssertEqual(LineEndings.detect("a\r\nb\r\n").dominant, .crlf)
        XCTAssertEqual(LineEndings.detect("a\rb\r").dominant, .cr)
        XCTAssertFalse(LineEndings.detect("a\r\nb\r\n").mixed)
    }

    func testNoLineBreaksIsLF() {
        XCTAssertEqual(LineEndings.detect(""), DetectedLineEnding(dominant: .lf, mixed: false))
        XCTAssertEqual(LineEndings.detect("abc").dominant, .lf)
    }

    func testMixedReportsTheMajority() {
        let d = LineEndings.detect("a\r\nb\r\nc\nd")
        XCTAssertEqual(d.dominant, .crlf)
        XCTAssertTrue(d.mixed)
    }

    func testNormalizeAndApplyRoundTrip() {
        let norm = LineEndings.normalize("one\r\ntwo\rthree\nfour")
        XCTAssertEqual(norm, "one\ntwo\nthree\nfour")
        XCTAssertEqual(LineEndings.apply(norm, .crlf).utf8.count, norm.utf8.count + 3)
        XCTAssertEqual(Array(LineEndings.apply(norm, .crlf).utf8), Array("one\r\ntwo\r\nthree\r\nfour".utf8))
        XCTAssertEqual(Array(LineEndings.apply(norm, .cr).utf8), Array("one\rtwo\rthree\rfour".utf8))
        XCTAssertEqual(LineEndings.apply(norm, .lf), norm)
    }

    func testTrailingNewlineIsPreserved() {
        XCTAssertEqual(Array(LineEndings.apply("a\n", .crlf).utf8), Array("a\r\n".utf8))
        XCTAssertEqual(LineEndings.normalize("a\r\n"), "a\n")
    }
}

final class RecentTests: XCTestCase {
    func testNewestFirstDeduplicatedAndBounded() {
        var r = RecentList(max: 3)
        for p in ["a", "b", "c", "a", "d"] { r.push(p) }
        XCTAssertEqual(r.items, ["d", "a", "c"])
        r.remove("a")
        XCTAssertEqual(r.items, ["d", "c"])
        r.clear()
        XCTAssertTrue(r.items.isEmpty)
    }
}

final class TextOpsTests: XCTestCase {
    func testSortingVariants() {
        let t = "b\nA\nc\na"
        XCTAssertEqual(TextOps.sortLines(t), "A\na\nb\nc")
        XCTAssertEqual(TextOps.sortLines(t, SortOptions(caseInsensitive: true)), "A\na\nb\nc")
        XCTAssertEqual(TextOps.sortLines(t, SortOptions(descending: true)), "c\nb\na\nA")
        XCTAssertEqual(TextOps.sortLines("f10\nf2\nf1", SortOptions(numeric: true)), "f1\nf2\nf10")
        XCTAssertEqual(TextOps.sortLines("f10\nf2\nf1"), "f1\nf10\nf2")
    }

    func testDedupeBlankReverse() {
        XCTAssertEqual(TextOps.dedupeLines("a\nb\na\nc\nb"), "a\nb\nc")
        XCTAssertEqual(TextOps.removeBlankLines("a\n\n  \nb"), "a\nb")
        XCTAssertEqual(TextOps.reverseLines("1\n2\n3"), "3\n2\n1")
    }

    func testTrimming() {
        XCTAssertEqual(TextOps.trimTrailing("a  \n\tb\t \n"), "a\n\tb\n")
        XCTAssertEqual(TextOps.trimLeading("  a\n\tb"), "a\nb")
    }

    func testJoining() {
        XCTAssertEqual(TextOps.joinLines("foo(\n    a,\n    b\n)"), "foo( a, b )")
        XCTAssertEqual(TextOps.joinLines("one  \n\n two"), "one two")
        XCTAssertEqual(TextOps.joinLines("solo"), "solo")
    }

    func testDuplicate() { XCTAssertEqual(TextOps.duplicateLines("a\nb"), "a\nb\na\nb") }

    func testCaseConversion() {
        XCTAssertEqual(TextOps.toUpper("straße"), "STRASSE")
        XCTAssertEqual(TextOps.toLower("ABC"), "abc")
        XCTAssertEqual(TextOps.toTitle("hello wORLD it's-me"), "Hello World It's-Me")
        XCTAssertEqual(TextOps.swapCase("aBc1"), "AbC1")
    }

    func testIndentAndUnindent() {
        XCTAssertEqual(TextOps.indent("a\n\nb", .spaces(4)), "    a\n\n    b")
        XCTAssertEqual(TextOps.indent("a", .tabs), "\ta")
        XCTAssertEqual(TextOps.unindent("    a\n  b\n\tc\nd", width: 4), "a\nb\nc\nd")
        XCTAssertEqual(TextOps.unindent("      a", width: 4), "  a")
        XCTAssertEqual(TextOps.indent("x", .spaces(2)), "  x")
        XCTAssertEqual(TextOps.indent("x", .spaces(8)), "        x")
        XCTAssertEqual(IndentStyle.spaces(0).unit, " ")
    }

    func testMovingLines() {
        var v = ["a", "b", "c", "d"]
        XCTAssertTrue(TextOps.moveLines(&v, start: 1, end: 2, up: true))
        XCTAssertEqual(v, ["b", "c", "a", "d"])
        XCTAssertTrue(TextOps.moveLines(&v, start: 0, end: 1, up: false))
        XCTAssertEqual(v, ["a", "b", "c", "d"])
        XCTAssertFalse(TextOps.moveLines(&v, start: 0, end: 0, up: true))
        XCTAssertFalse(TextOps.moveLines(&v, start: 3, end: 3, up: false))
        XCTAssertFalse(TextOps.moveLines(&v, start: 2, end: 9, up: true))
    }

    func testIndentDetection() {
        XCTAssertEqual(TextOps.detectIndent("a\n\tb\n\tc"), .tabs)
        XCTAssertEqual(TextOps.detectIndent("a\n  b\n    c\n  d"), .spaces(2))
        XCTAssertEqual(TextOps.detectIndent("a\n    b\n        c\n    d"), .spaces(4))
        XCTAssertNil(TextOps.detectIndent("no indents\nat all"))
    }
}

final class CommentTests: XCTestCase {
    let sl = { (m: String) in CommentSyntax(line: m) }
    let html = CommentSyntax(block: ("<!--", "-->"))
    let css = CommentSyntax(block: ("/*", "*/"))

    func testCommentsAtMinimumIndentationAndSkipsBlankLines() {
        XCTAssertEqual(Comments.toggleLineComment("    a\n\n      b\n    c", sl("//")),
                       "    // a\n\n    //   b\n    // c")
    }

    func testUncommentsWhenEverythingIsCommented() {
        XCTAssertEqual(Comments.toggleLineComment("    // a\n\n    //   b\n    //c", sl("//")),
                       "    a\n\n      b\n    c")
    }

    func testMixedStateCommentsEverything() {
        XCTAssertEqual(Comments.toggleLineComment("# a\nb", sl("#")), "# # a\n# b")
    }

    func testRoundTripRestoresTheOriginal() {
        let t = "fn x() {\n    let y = 1;\n\n\treturn;\n}"
        for m in ["//", "#", "--"] {
            let c = Comments.toggleLineComment(t, sl(m))!
            XCTAssertNotEqual(c, t)
            XCTAssertEqual(Comments.toggleLineComment(c, sl(m)), t, m)
        }
    }

    func testBlankOnlySelectionIsUntouched() {
        XCTAssertEqual(Comments.toggleLineComment("\n  \n", sl("#")), "\n  \n")
    }

    func testDocCommentsAreNotUncommentedAsPlainOnes() {
        XCTAssertEqual(Comments.toggleLineComment("/// doc\n//! inner", sl("//")), "// /// doc\n// //! inner")
        XCTAssertEqual(Comments.toggleLineComment("// a\n/// b", sl("//")), "// // a\n// /// b")
    }

    func testTabIndentationIsPreserved() {
        XCTAssertEqual(Comments.toggleLineComment("\ta\n\t\tb", sl("#")), "\t# a\n\t# \tb")
    }

    func testBlockOnlyLanguagesWrapEachLine() {
        let c = Comments.toggleLineComment("<p>a</p>\n  <p>b</p>", html)!
        XCTAssertEqual(c, "<!-- <p>a</p> -->\n<!--   <p>b</p> -->")
        XCTAssertEqual(Comments.toggleLineComment(c, html), "<p>a</p>\n  <p>b</p>")
    }

    func testBlockToggleWrapsAndUnwrapsTheWholeText() {
        let c = Comments.toggleBlockComment("  a: 1;\nb: 2;", css)!
        XCTAssertEqual(c, "  /* a: 1;\nb: 2; */")
        XCTAssertEqual(Comments.toggleBlockComment(c, css), "  a: 1;\nb: 2;")
        XCTAssertNil(Comments.toggleBlockComment("x", sl("#")))
    }

    func testCommentState() {
        XCTAssertEqual(Comments.lineCommentState("# a\n\n# b", sl("#")), true)
        XCTAssertEqual(Comments.lineCommentState("# a\nb", sl("#")), false)
        XCTAssertNil(Comments.lineCommentState("\n ", sl("#")))
        XCTAssertNil(Comments.lineCommentState("x", CommentSyntax()))
        XCTAssertEqual(Comments.lineCommentState("<!-- a -->", html), true)
    }

    func testLanguagesTable() {
        XCTAssertNil(Comments.toggleLineComment("{}", CommentSyntax()))
        XCTAssertTrue(Comments.syntax(forLanguage: "json").isEmpty)
        XCTAssertEqual(Comments.syntax(forLanguage: "yaml"), sl("#"))
        XCTAssertEqual(Comments.syntax(forLanguage: "html"), html)
        XCTAssertTrue(Comments.syntax(forLanguage: "unknown-lang").isEmpty)
        XCTAssertTrue(Comments.syntax(forLanguage: nil).isEmpty)
    }
}

final class LanguageTests: XCTestCase {
    func f(_ name: String? = nil, _ head: String = "", _ tail: String = "") -> String? {
        Languages.fallbackLanguage(fileName: name, head: head, tail: tail)
    }

    func testFileNames() {
        XCTAssertEqual(f("Makefile"), "makefile")
        XCTAssertEqual(f("Dockerfile"), "dockerfile")
        XCTAssertEqual(f(".bashrc"), "sh")
        XCTAssertNil(f("notes.txt"))
    }

    func testShebangs() {
        XCTAssertEqual(f(nil, "#!/usr/bin/env python3"), "python3")
        XCTAssertEqual(f(nil, "#!/usr/bin/python3.11"), "python3")
        XCTAssertEqual(f(nil, "#!/usr/bin/python2"), "python")
        XCTAssertEqual(f(nil, "#!/bin/bash -e"), "sh")
        XCTAssertEqual(f(nil, "#!/usr/bin/env -S node --flag"), "js")
        XCTAssertEqual(f(nil, "#!/usr/bin/env FOO=1 ruby"), "ruby")
        XCTAssertEqual(f(nil, "#!/usr/bin/perl\nprint 1"), "perl")
        XCTAssertNil(f(nil, "# not a shebang"))
        XCTAssertNil(f(nil, "#!/opt/weird"))
    }

    func testModelines() {
        XCTAssertEqual(f(nil, "x\n# vim: set ft=python :"), "python3")
        XCTAssertEqual(f(nil, "", "a\n// vim: filetype=rust"), "rust")
        XCTAssertEqual(f(nil, "# -*- mode: ruby -*-"), "ruby")
        XCTAssertEqual(f(nil, "# -*- python -*-"), "python3")
        XCTAssertNil(f(nil, "ft=python without vim marker"))
    }

    func testFileNameBeatsShebang() { XCTAssertEqual(f("Makefile", "#!/bin/bash"), "makefile") }
}

final class SearchTests: XCTestCase {
    func q(_ p: String, regex: Bool = false, whole: Bool = false, cs: Bool = false) -> SearchQuery {
        SearchQuery(pattern: p, regex: regex, caseSensitive: cs, wholeWord: whole)
    }

    func testRegexSourceWrapsWholeWords() {
        XCTAssertEqual(Search.regexSource(q("a.b")), "a\\.b")
        XCTAssertEqual(Search.regexSource(q("a.b", regex: true)), "a.b")
        XCTAssertEqual(Search.regexSource(q("cat", whole: true)), "\\bcat\\b")
        XCTAssertEqual(Search.regexSource(q("a|b", regex: true, whole: true)), "\\b(?:a|b)\\b")
    }

    func testPlainSearchTreatsPunctuationLiterally() throws {
        XCTAssertEqual(try Search.matches(in: "a.b axb", q("a.b")).count, 1)
        XCTAssertEqual(try Search.matches(in: "Cat cat", q("cat")).count, 2)
        XCTAssertEqual(try Search.matches(in: "Cat cat", q("cat", cs: true)).count, 1)
        XCTAssertEqual(try Search.matches(in: "cat concat cat.", q("cat", whole: true)).count, 2)
    }

    func testAnchorsMatchAtLineBoundariesAndDotStopsAtNewline() throws {
        XCTAssertEqual(try Search.matches(in: "a\nb\nc", q("^", regex: true)).count, 3)
        XCTAssertEqual(try Search.matches(in: "ab\ncd", q("b.c", regex: true)).count, 0)
        XCTAssertEqual(try Search.matches(in: "ab\ncd", q("b\\nc", regex: true)).count, 1)
    }

    func testInvalidRegexReportsAMessage() {
        XCTAssertNotNil(Search.validate(q("(", regex: true)))
        XCTAssertNil(Search.validate(q("a+", regex: true)))
        XCTAssertNil(Search.validate(q("", regex: true)))
    }

    func testReplacementForms() throws {
        let rx = q(#"(\w+)-(\w+)"#, regex: true)
        func r(_ t: String) throws -> String { try Search.replaceAll(in: "ab-cd", rx, with: t).text }
        XCTAssertEqual(try r("$2-$1"), "cd-ab")
        XCTAssertEqual(try r(#"\2-\1"#), "cd-ab")
        XCTAssertEqual(try r("${1}0"), "ab0")
        XCTAssertEqual(try r("[$0]"), "[ab-cd]")
        XCTAssertEqual(try r("cost $$5"), "cost $5")
        XCTAssertEqual(try r(#"a\tb\nc\\"#), "a\tb\nc\\")
        XCTAssertEqual(try r("$x and $"), "$x and $")
        XCTAssertEqual(try r("${name}"), "${name}")
    }

    func testPlainReplacementIsLiteral() throws {
        let out = try Search.replaceAll(in: "a b a", q("a"), with: "$1 \\n")
        XCTAssertEqual(out.text, "$1 \\n b $1 \\n")
        XCTAssertEqual(out.count, 2)
    }

    func testZeroLengthMatchesTerminate() throws {
        let out = try Search.replaceAll(in: "a\nb", q("^", regex: true), with: "> ")
        XCTAssertEqual(out.text, "> a\n> b")
        XCTAssertEqual(out.count, 2)
    }

    func testReplaceWithinARange() throws {
        let out = try Search.replaceAll(in: "a a a", q("a"), with: "x", range: NSRange(location: 2, length: 3))
        XCTAssertEqual(out.text, "a x x")
    }

    func testUnmatchedGroupExpandsToNothing() throws {
        let out = try Search.replaceAll(in: "a", q("(a)|(b)", regex: true), with: "[$2]")
        XCTAssertEqual(out.text, "[]")
    }
}

final class SessionTests: XCTestCase {
    func testRoundTripsThroughJSON() throws {
        var s = Session()
        var t = TabRecord(untitled: "Untitled")
        t.bufferFile = TabRecord.bufferFileName(for: t.id)
        t.cursor = CursorPosition(line: 41, column: 7)
        t.selection = SelectionRange(start: CursorPosition(line: 1, column: 2), end: CursorPosition(line: 3, column: 4))
        t.base = DiskState(mtimeNs: 1_761_300_000_000_000_000, size: 12, sha256: "ab")
        t.lineEnding = .crlf
        s.tabs = [t]
        s.activeTab = t.id
        let again = try Session.parse(s.toJSON())
        XCTAssertEqual(again, s)
    }

    func testParseToleratesMissingOptionalKeys() throws {
        let json = #"{"version":1,"tabs":[{"id":"x","title":"t","encoding":"UTF-8","line_ending":"lf"}]}"#
        let s = try Session.parse(Data(json.utf8))
        XCTAssertEqual(s.tabs[0].path, nil)
        XCTAssertFalse(s.tabs[0].dirty)
        XCTAssertEqual(s.closedTabs.count, 0)
    }

    func testTooNewAndGarbage() {
        XCTAssertThrowsError(try Session.parse(Data(#"{"version":2,"tabs":42}"#.utf8))) {
            XCTAssertEqual($0 as? SessionParseError, .tooNew(2))
        }
        XCTAssertThrowsError(try Session.parse(Data("not json".utf8)))
        XCTAssertThrowsError(try Session.parse(Data(#"{"version":1}"#.utf8)))
    }

    func testClosedTabsAreBoundedNewestFirst() {
        var s = Session()
        for i in 0..<25 { s.rememberClosed(TabRecord(untitled: "t\(i)")) }
        XCTAssertEqual(s.closedTabs.count, maxClosedTabs)
        XCTAssertEqual(s.closedTabs[0].title, "t24")
    }

    func testNeedsBuffer() {
        var t = TabRecord(untitled: "U")
        XCTAssertFalse(t.needsBuffer(hasText: false))
        XCTAssertTrue(t.needsBuffer(hasText: true))
        t.path = "/x"
        XCTAssertFalse(t.needsBuffer(hasText: true))
        t.dirty = true
        XCTAssertTrue(t.needsBuffer(hasText: false))
    }

    func testReconcile() {
        let a = DiskState(mtimeNs: 1, size: 5, sha256: "h")
        XCTAssertEqual(SessionTools.reconcile(base: a, disk: a), .inSync)
        XCTAssertEqual(SessionTools.reconcile(base: a, disk: DiskState(mtimeNs: 2, size: 5, sha256: "h")), .inSync)
        XCTAssertEqual(SessionTools.reconcile(base: a, disk: DiskState(mtimeNs: 2, size: 5, sha256: "z")), .diskChanged)
        XCTAssertEqual(SessionTools.reconcile(base: a, disk: DiskState(mtimeNs: 1, size: 6, sha256: "h")), .diskChanged)
        XCTAssertEqual(SessionTools.reconcile(base: a, disk: nil), .missing)
        XCTAssertEqual(SessionTools.reconcile(base: nil, disk: a), .diskChanged)
    }

    func testSHA256() {
        XCTAssertEqual(SessionTools.sha256Hex(Array("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

final class LineIndexTests: XCTestCase {
    func testLinesAndOffsets() {
        let ix = LineIndex("ab\n\ncde")
        XCTAssertEqual(ix.lineCount, 3)
        XCTAssertEqual(ix.line(forOffset: 0), 0)
        XCTAssertEqual(ix.line(forOffset: 2), 0)  // just before the newline
        XCTAssertEqual(ix.line(forOffset: 3), 1)  // the empty line
        XCTAssertEqual(ix.line(forOffset: 4), 2)
        XCTAssertEqual(ix.line(forOffset: 7), 2)  // the very end
        XCTAssertEqual(ix.lineRange(2), NSRange(location: 4, length: 3))
        XCTAssertEqual(ix.lineRange(1), NSRange(location: 3, length: 0))
        XCTAssertEqual(ix.offset(line: 2, column: 99), 7)
    }

    func testTrailingNewlineStartsAnEmptyLine() {
        let ix = LineIndex("a\n")
        XCTAssertEqual(ix.lineCount, 2)
        XCTAssertEqual(ix.lineRange(1), NSRange(location: 2, length: 0))
        XCTAssertEqual(LineIndex("").lineCount, 1)
    }

    func testSurrogatePairsCountAsTwoUnits() {
        let ix = LineIndex("𝄞\nx")
        XCTAssertEqual(ix.lineStart(1), 3)
    }

    func testLargeText() {
        let text = String(repeating: "line\n", count: 200_000)
        XCTAssertEqual(LineIndex(text).lineCount, 200_001)
    }
}

final class LanguageGuessTests: XCTestCase {
    func testExtensionsThenFallbacks() {
        XCTAssertEqual(Languages.guess(fileName: "a.RS", head: "", tail: ""), "rust")
        XCTAssertEqual(Languages.guess(fileName: "x.yml", head: "", tail: ""), "yaml")
        XCTAssertEqual(Languages.guess(fileName: "Makefile", head: "", tail: ""), "makefile")
        XCTAssertEqual(Languages.guess(fileName: "run", head: "#!/bin/sh", tail: ""), "sh")
        XCTAssertNil(Languages.guess(fileName: "notes.txt", head: "hello", tail: ""))
        XCTAssertEqual(Languages.displayName("python3"), "Python")
        XCTAssertEqual(Languages.displayName(nil), "Plain Text")
    }

    func testEveryLanguageInTheMenuHasUniqueId() {
        XCTAssertEqual(Set(Languages.all.map(\.id)).count, Languages.all.count)
    }
}
