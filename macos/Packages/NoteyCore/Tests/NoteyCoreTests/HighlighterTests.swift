import XCTest
@testable import NoteyCore

final class HighlighterTests: XCTestCase {
    /// The kinds found, with the text each one covers.
    func lex(_ id: String, _ text: String) -> [(TokenKind, String)] {
        let ns = text as NSString
        return Highlighter.tokens(for: id, in: text).map { ($0.kind, ns.substring(with: $0.range)) }
    }

    func has(_ id: String, _ text: String, _ kind: TokenKind, _ covers: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = lex(id, text)
        XCTAssertTrue(found.contains { $0.0 == kind && $0.1 == covers }, "\(id): expected \(kind) “\(covers)” in \(found)", file: file, line: line)
    }

    func lacks(_ id: String, _ text: String, _ kind: TokenKind, _ covers: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(lex(id, text).contains { $0.0 == kind && $0.1 == covers }, "\(id): did not expect \(kind) “\(covers)”", file: file, line: line)
    }

    func testEveryLanguageInTheSpecListIsSupported() {
        // spec §7.2
        for id in ["rust", "c", "cpp", "c-sharp", "go", "java", "kotlin", "swift", "js", "typescript", "python3", "ruby", "php", "lua", "sh", "perl", "sql", "html", "css", "scss", "xml", "json", "yaml", "toml", "ini", "markdown", "rst", "latex", "dockerfile", "makefile", "cmake", "diff", "log"] {
            XCTAssertTrue(Highlighter.supports(id), id)
        }
        for l in Languages.all where l.id != "plain" && l.id != "gitignore" { XCTAssertTrue(Highlighter.supports(l.id), "menu offers \(l.id) but it has no highlighter") }
        XCTAssertTrue(Highlighter.tokens(for: "plain", in: "let x = 1").isEmpty)
        XCTAssertTrue(Highlighter.tokens(for: nil, in: "let x = 1").isEmpty)
    }

    func testRust() {
        let src = "fn main() { let s = \"hi\"; // note\n    let c = 'a'; let r: &'static str = x; /* b /* nested */ */ 0xFF_u8 }"
        has("rust", src, .keyword, "fn")
        has("rust", src, .keyword, "let")
        has("rust", src, .string, "\"hi\"")
        has("rust", src, .comment, "// note")
        has("rust", src, .string, "'a'")
        has("rust", src, .type, "'static")
        has("rust", src, .comment, "/* b /* nested */ */")
        has("rust", src, .number, "0xFF_u8")
    }

    func testCFamilyPreprocessorAndComments() {
        let src = "#include <stdio.h>\nint main(void) { return 0; } // done\n"
        has("c", src, .preprocessor, "#include <stdio.h>")
        has("c", src, .type, "int")
        has("c", src, .keyword, "return")
        has("c", src, .number, "0")
        has("c", src, .comment, "// done")
    }

    func testPythonStringsDecoratorsAndTripleQuotes() {
        let src = "@decorator\ndef f(x):\n    \"\"\"doc\n    string\"\"\"\n    return None  # c\n"
        has("python3", src, .attribute, "@decorator")
        has("python3", src, .keyword, "def")
        has("python3", src, .string, "\"\"\"doc\n    string\"\"\"")
        has("python3", src, .constant, "None")
        has("python3", src, .comment, "# c")
    }

    func testJavaScriptTemplateLiteralsSpanLines() {
        has("js", "const a = `x\ny ${z}`;", .string, "`x\ny ${z}`")
        has("typescript", "interface A { n: number }", .type, "number")
    }

    func testStringsStopAtTheEndOfTheLineWhenNotMultiline() {
        let found = lex("js", "let a = \"oops\nlet b = 1")
        XCTAssertTrue(found.contains { $0.0 == .string && $0.1 == "\"oops" }, "\(found)")
        has("js", "let a = \"oops\nlet b = 1", .keyword, "let")
    }

    func testEscapedQuotesDoNotEndAString() {
        has("js", #"x = "a\"b" + 1"#, .string, #""a\"b""#)
    }

    func testShellHashIsACommentOnlyAfterWhitespace() {
        has("sh", "echo $# # real\n", .comment, "# real")
        lacks("sh", "echo $#\n", .comment, "#")
        has("sh", "if [ -n \"$HOME\" ]; then echo ok; fi", .keyword, "then")
        has("sh", "echo $HOME ${USER}", .variable, "$HOME")
        has("sh", "echo $HOME ${USER}", .variable, "${USER}")
    }

    func testSQLIsCaseInsensitive() {
        has("sql", "SELECT name FROM t WHERE x = 'a''b' -- c", .keyword, "SELECT")
        has("sql", "select 1 from t", .keyword, "from")
        has("sql", "SELECT 'it''s'", .string, "'it'")
    }

    func testJSONKeysAndValues() {
        let src = "{\"name\": \"x\", \"n\": -1.5e3, \"ok\": true}"
        has("json", src, .key, "\"name\"")
        has("json", src, .string, "\"x\"")
        has("json", src, .constant, "true")
        has("json", src, .number, "1.5e3")
    }

    func testYAMLKeysCommentsAndDocumentMarkers() {
        let src = "---\nname: web  # tail\nitems:\n  - port: 80\n  - \"quoted\": yes\nurl: http://x/y\n"
        has("yaml", src, .preprocessor, "---")
        has("yaml", src, .key, "name")
        has("yaml", src, .comment, "# tail")
        has("yaml", src, .key, "port")
        has("yaml", src, .constant, "yes")
        has("yaml", src, .key, "url")
        lacks("yaml", src, .key, "http")
    }

    func testINIAndTOML() {
        let src = "[server]\nhost = \"a\"  # c\n; note\nport=80\n"
        has("toml", src, .heading, "[server]")
        has("toml", src, .key, "host")
        has("toml", src, .key, "port")
        has("ini", src, .comment, "; note")
    }

    func testMarkdown() {
        let src = "# Title\n\ntext with `code` and [link](http://x)\n\n- item\n1. one\n> quote\n```\nfn x() {}\n```\n"
        has("markdown", src, .heading, "# Title")
        has("markdown", src, .string, "`code`")
        has("markdown", src, .tag, "(http://x)")
        has("markdown", src, .keyword, "-")
        has("markdown", src, .keyword, "1.")
        has("markdown", src, .comment, "> quote")
        has("markdown", src, .string, "fn x() {}")
        lacks("markdown", "#nospace", .heading, "#nospace")
    }

    func testDiff() {
        let src = "--- a/f\n+++ b/f\n@@ -1 +1 @@\n-old\n+new\n context\n"
        has("diff", src, .heading, "--- a/f")
        has("diff", src, .keyword, "@@ -1 +1 @@")
        has("diff", src, .removed, "-old")
        has("diff", src, .added, "+new")
    }

    func testHTMLAndXML() {
        let src = "<!-- c --><div class=\"a\" id='b'>text</div><br/>"
        has("html", src, .comment, "<!-- c -->")
        has("html", src, .tag, "<div")
        has("html", src, .attribute, "class")
        has("html", src, .string, "\"a\"")
        has("html", src, .tag, "</div")
        has("xml", "<?xml version=\"1.0\"?>", .tag, "<?xml")
    }

    func testCSS() {
        let src = "a:hover { color: #fff; margin: 10px !important; } /* c */ @media (x) {}"
        has("css", src, .key, "color")
        has("css", src, .number, "#fff")
        has("css", src, .number, "10px")
        has("css", src, .comment, "/* c */")
        has("css", src, .attribute, "@media")
        lacks("css", src, .key, "a")
    }

    func testDockerfileMakefileCMakeLua() {
        has("dockerfile", "FROM alpine\nRUN echo $X # c\n", .keyword, "FROM")
        has("dockerfile", "FROM alpine\nRUN echo $X\n", .variable, "$X")
        has("makefile", "all: deps\n\t$(CC) -o x\n", .type, "all")
        has("makefile", "all: deps\n\t$(CC) -o x\n", .variable, "$(CC)")
        has("cmake", "IF(WIN32)\nendif()", .keyword, "IF")
        has("lua", "local x = [[a\nb]] --[[ c ]]", .string, "[[a\nb]]")
        has("lua", "local x = [[a\nb]] --[[ c ]]", .comment, "--[[ c ]]")
    }

    func testLog() {
        let src = "2026-12-09 18:00:01 ERROR failed\n2026-12-09 WARN slow\nINFO ok"
        has("log", src, .removed, "ERROR")
        has("log", src, .constant, "WARN")
        has("log", src, .added, "INFO")
        has("log", src, .number, "2026-12-09")
    }

    func testTokensAreInBoundsAndNonEmptyForEveryLanguage() {
        let sample = "fn main() { \"x\" // c\n}\n# h\n<a b=\"c\">\n[s]\nk: v\n-x\n+y\n"
        let n = (sample as NSString).length
        for l in Languages.all {
            for t in Highlighter.tokens(for: l.id, in: sample) {
                XCTAssertTrue(t.location >= 0 && t.length > 0 && t.location + t.length <= n, "\(l.id): \(t)")
            }
        }
    }

    func testUnterminatedConstructsDoNotCrash() {
        for id in ["rust", "c", "js", "python3", "html", "css", "markdown", "yaml", "lua", "sh"] {
            for text in ["/* open", "\"open", "'", "<", "<a b=\"", "```", "[[", "${", "#!/", "", "\n\n", "\u{1F600} \u{1F600}\"", "\\"] {
                _ = Highlighter.tokens(for: id, in: text)
            }
        }
    }

    func testFiveMegabytesAreLexedInReasonableTime() {
        let line = "let value = compute(42, \"text\") // trailing comment\n"
        let text = String(repeating: line, count: (5 << 20) / line.utf8.count)
        let start = Date()
        let tokens = Highlighter.tokens(for: "swift", in: text)
        let seconds = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(tokens.count, 100_000)
        XCTAssertLessThan(seconds, 8, "5 MB took \(seconds)s")
        print("highlight 5MB: \(seconds)s, \(tokens.count) tokens")
    }
}
