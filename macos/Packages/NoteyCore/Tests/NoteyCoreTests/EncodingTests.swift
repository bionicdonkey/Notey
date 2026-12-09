import XCTest
@testable import NoteyCore

final class EncodingTests: XCTestCase {
    func testEveryOfferedEncodingResolvesOnThisMac() {
        let missing = TextEncoding.legacyNames.filter { TextEncoding(name: $0) == nil }
        XCTAssertEqual(missing, [], "legacy encodings Foundation cannot provide")
        XCTAssertEqual(TextEncoding.all.count, 5 + TextEncoding.legacyNames.count)
    }

    func testEmptyAndAsciiAreCertainUTF8() {
        for b in [[UInt8](), Array("hello\n".utf8)] {
            let d = Encodings.decode(b)
            XCTAssertEqual(d.encoding, .utf8)
            XCTAssertEqual(d.confidence, .certain)
            XCTAssertFalse(d.bom)
        }
    }

    func testUTF8BOMIsStrippedAndRemembered() {
        let d = Encodings.decode([0xEF, 0xBB, 0xBF] + Array("hi".utf8))
        XCTAssertEqual(d.text, "hi")
        XCTAssertTrue(d.bom)
        XCTAssertEqual(d.encoding, .utf8)
    }

    func testUnicodeBOMs() {
        for e in [TextEncoding.utf16LE, .utf16BE, .utf32LE, .utf32BE] {
            let bytes = Encodings.encode("héllo 𝄞\n", e, bom: true, ending: .lf).bytes
            let d = Encodings.decode(bytes)
            XCTAssertEqual(d.encoding, e)
            XCTAssertTrue(d.bom)
            XCTAssertEqual(d.text, "héllo 𝄞\n")
            XCTAssertFalse(d.hadErrors)
        }
    }

    func testUTF32LEIsNotMistakenForUTF16LE() {
        let d = Encodings.decode([0xFF, 0xFE, 0, 0, 0x61, 0, 0, 0])
        XCTAssertEqual(d.encoding, .utf32LE)
        XCTAssertEqual(d.text, "a")
    }

    func testUTF16WithoutBOMIsAGuess() {
        let le = Encodings.encode("hello world, this is text", .utf16LE, bom: false, ending: .lf).bytes
        let d = Encodings.decode(le)
        XCTAssertEqual(d.encoding, .utf16LE)
        XCTAssertEqual(d.confidence, .guessed)
        XCTAssertEqual(d.text, "hello world, this is text")
        let be = Encodings.encode("hello world, this is text", .utf16BE, bom: false, ending: .lf).bytes
        XCTAssertEqual(Encodings.decode(be).encoding, .utf16BE)
    }

    func testLegacyRoundTripsForcedDecode() {
        for (name, text) in [
            ("Shift_JIS", "これは日本語のテキストです。文字コードの判定を確認します。"),
            ("GBK", "这是一个用于检测字符编码的中文文本示例。"),
            ("KOI8-R", "Привет, мир! Это длинная строка текста."),
            ("windows-1251", "Привет, мир!"),
            ("EUC-KR", "한국어 텍스트입니다"),
            ("Big5", "這是一段繁體中文"),
            ("EUC-JP", "日本語のテキスト"),
        ] {
            let e = enc(name)
            let bytes = Encodings.encode(text, e, bom: false, ending: .lf).bytes
            XCTAssertEqual(Encodings.decode(bytes, forced: e).text, text, name)
        }
    }

    func testUndetectableFallsBackToALegacyEncodingNeverUTF8() {
        let d = Encodings.decode([0x80, 0x81, 0xFF, 0xFE, 0x41])
        guard case .legacy = d.encoding else { return XCTFail("\(d.encoding)") }
    }

    func testForcedEncodingWinsAndReportsErrors() {
        let d = Encodings.decode([0x63, 0x61, 0x66, 0xE9], forced: .utf8)
        XCTAssertTrue(d.hadErrors)
        XCTAssertTrue(d.text.unicodeScalars.contains("\u{FFFD}"))
        XCTAssertEqual(d.confidence, .certain)
        let l = Encodings.decode([0x63, 0x61, 0x66, 0xE9], forced: enc("windows-1252"))
        XCTAssertEqual(l.text, "café")
        XCTAssertFalse(l.hadErrors)
    }

    func testInvalidUTF16AndUTF32AreFlagged() {
        XCTAssertTrue(Encodings.decode([0x00, 0xD8, 0x41, 0x00], forced: .utf16LE).hadErrors)
        XCTAssertTrue(Encodings.decode([0x41, 0x00, 0x00], forced: .utf16LE).hadErrors)
        XCTAssertTrue(Encodings.decode([0xFF, 0xFF, 0xFF, 0xFF], forced: .utf32LE).hadErrors)
    }

    func testLineEndingsAreDetectedThenNormalised() {
        let d = Encodings.decode(Array("a\r\nb\r\n".utf8))
        XCTAssertEqual(d.text, "a\nb\n")
        XCTAssertEqual(d.lineEnding, .crlf)
        XCTAssertFalse(d.mixedEndings)
        XCTAssertTrue(Encodings.decode(Array("a\r\nb\n".utf8)).mixedEndings)
    }

    func testUnicodeRoundTripsThroughEveryUnicodeEncoding() {
        let s = "Mixed: ASCII, é, ß, Ж, 日本, 𝄞, emoji 😀\nline two\n"
        for e in [TextEncoding.utf8, .utf16LE, .utf16BE, .utf32LE, .utf32BE] {
            for bom in [true, false] {
                for ending in [LineEnding.lf, .crlf, .cr] {
                    let bytes = Encodings.encode(s, e, bom: bom, ending: ending).bytes
                    let d = Encodings.decode(bytes, forced: e)
                    XCTAssertEqual(d.text, s, "\(e) bom=\(bom) \(ending)")
                    XCTAssertEqual(d.bom, bom)
                }
            }
        }
    }

    func testLossyConversionIsReportedWithPositions() {
        let e = enc("windows-1252")
        let out = Encodings.encode("ok é\nbad Ж and 日\n", e, bom: false, ending: .lf)
        XCTAssertEqual(out.unmappable, [
            Unmappable(line: 2, column: 5, ch: "Ж"),
            Unmappable(line: 2, column: 11, ch: "日"),
        ])
        // Saving anyway writes `?` for each and changes nothing else.
        XCTAssertEqual(String(decoding: out.bytes.filter { $0 < 0x80 }, as: UTF8.self), "ok \nbad ? and ?\n")
        XCTAssertTrue(Encodings.checkConvertible("plain é", e).isEmpty)
        XCTAssertTrue(Encodings.checkConvertible("日本", .utf16LE).isEmpty)
    }

    func testNamesRoundTripAndUnsupportedAreRejected() {
        for e in TextEncoding.all { XCTAssertEqual(TextEncoding(name: e.name), e, e.name) }
        for bad in ["ISO-2022-JP", "replacement", "x-user-defined", "nope"] { XCTAssertNil(TextEncoding(name: bad), bad) }
    }

    // MARK: the shared fixtures, which the Linux app checks too

    struct Case {
        let file: String, encoding: String, bom: Bool, ending: LineEnding, certain: Bool, contains: String
    }

    let cases: [Case] = [
        Case(file: "utf8_plain.txt", encoding: "UTF-8", bom: false, ending: .lf, certain: true, contains: "second line"),
        Case(file: "utf8_bom_crlf.txt", encoding: "UTF-8", bom: true, ending: .crlf, certain: true, contains: "bom and crlf é"),
        Case(file: "utf16le_bom.txt", encoding: "UTF-16LE", bom: true, ending: .crlf, certain: true, contains: "héllo 𝄞"),
        Case(file: "utf16be_bom.txt", encoding: "UTF-16BE", bom: true, ending: .lf, certain: true, contains: "UTF-16 BE with BOM"),
        Case(file: "utf32le_bom.txt", encoding: "UTF-32LE", bom: true, ending: .lf, certain: true, contains: "UTF-32 LE with BOM 𝄞"),
        Case(file: "utf16le_nobom.txt", encoding: "UTF-16LE", bom: false, ending: .lf, certain: false, contains: "no byte order mark"),
        Case(file: "cr_only.txt", encoding: "UTF-8", bom: false, ending: .cr, certain: true, contains: "line two"),
        Case(file: "no_trailing_newline.txt", encoding: "UTF-8", bom: false, ending: .lf, certain: true, contains: "no newline"),
        Case(file: "empty.txt", encoding: "UTF-8", bom: false, ending: .lf, certain: true, contains: ""),
        Case(file: "cp1251.txt", encoding: "windows-1251", bom: false, ending: .lf, certain: false, contains: "Привет, мир!"),
        Case(file: "sjis.txt", encoding: "Shift_JIS", bom: false, ending: .lf, certain: false, contains: "日本語のテキスト"),
        Case(file: "gbk.txt", encoding: "GBK", bom: false, ending: .lf, certain: false, contains: "中文文本"),
        Case(file: "latin1_cafe.txt", encoding: "windows-1252", bom: false, ending: .lf, certain: false, contains: "café très crème brûlée"),
    ]

    func testEveryFixtureIsDetectedAndDecoded() {
        for c in cases {
            let d = Encodings.decode(fixture(c.file))
            XCTAssertEqual(d.encoding.name, c.encoding, "\(c.file): encoding")
            XCTAssertEqual(d.bom, c.bom, "\(c.file): bom")
            XCTAssertEqual(d.lineEnding, c.ending, "\(c.file): line ending")
            XCTAssertEqual(d.confidence == .certain, c.certain, "\(c.file): confidence")
            XCTAssertTrue(c.contains.isEmpty || d.text.contains(c.contains), "\(c.file): text was \(d.text)")
            XCTAssertFalse(d.hadErrors, "\(c.file): unexpected decode errors")
            XCTAssertFalse(d.text.unicodeScalars.contains("\r"), "\(c.file): buffer text must be \\n only")
        }
    }

    func testEveryFixtureRoundTripsByteForByte() {
        for c in cases {
            let bytes = fixture(c.file)
            let d = Encodings.decode(bytes)
            let out = Encodings.encode(d.text, d.encoding, bom: d.bom, ending: d.lineEnding)
            XCTAssertEqual(out.bytes, bytes, "\(c.file): re-encoding changed the bytes")
            XCTAssertTrue(out.unmappable.isEmpty, c.file)
        }
    }

    func testMixedEndingsAreReportedAndNormalisedToTheMajority() {
        let d = Encodings.decode(fixture("mixed_endings.txt"))
        XCTAssertTrue(d.mixedEndings)
        XCTAssertEqual(d.text, "unix\ncrlf\ncr\nend\n")
        XCTAssertEqual(d.lineEnding, .lf)
    }

    func testReopeningWithAnotherEncodingChangesTheTextNotTheFile() {
        let bytes = fixture("cp1251.txt")
        let wrong = Encodings.decode(bytes, forced: enc("windows-1252"))
        let right = Encodings.decode(bytes, forced: enc("windows-1251"))
        XCTAssertTrue(right.text.contains("Привет"))
        XCTAssertFalse(wrong.text.contains("Привет"))
        XCTAssertEqual(wrong.confidence, .certain)
    }

    func testConvertingBetweenEncodingsReportsWhatWillBeLost() {
        let d = Encodings.decode(fixture("sjis.txt"))
        let toLatin = Encodings.encode(d.text, enc("windows-1252"), bom: false, ending: .lf)
        XCTAssertFalse(toLatin.unmappable.isEmpty)
        XCTAssertEqual(toLatin.unmappable[0].line, 1)
        let toUTF8 = Encodings.encode(d.text, .utf8, bom: false, ending: .lf)
        XCTAssertTrue(toUTF8.unmappable.isEmpty)
        XCTAssertEqual(Encodings.decode(toUTF8.bytes).text, d.text)
    }

    func testLineEndingsConvertOnSave() {
        let d = Encodings.decode(fixture("utf8_plain.txt"))
        for (ending, sep) in [(LineEnding.crlf, "\r\n"), (.cr, "\r"), (.lf, "\n")] {
            let out = Encodings.encode(d.text, .utf8, bom: false, ending: ending).bytes
            XCTAssertEqual(String(decoding: out, as: UTF8.self), "plain ascii\(sep)second line\(sep)")
        }
    }
}
