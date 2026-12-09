import Foundation

public enum TokenKind: UInt8, Sendable, CaseIterable {
    case keyword, type, string, comment, number, constant, preprocessor, tag, attribute, heading
    case added, removed, variable, key
}

/// A highlighted run, in UTF-16 offsets (what NSTextView uses). Where tokens overlap, the later
/// one in the array wins.
public struct Token: Equatable, Sendable {
    public var location: Int
    public var length: Int
    public var kind: TokenKind
    public var range: NSRange { NSRange(location: location, length: length) }
}

/// A table-driven highlighter: each language is a handful of rules (comments, strings, keywords)
/// run through one scanner, plus small line-based passes for the formats that are not code
/// (Markdown, YAML, diff, INI, logs, markup). Nothing here knows about AppKit.
public enum Highlighter {
    struct StringRule {
        var open: [UInt16]
        var close: [UInt16]
        var escapes = true
        var multiline = false
        init(_ open: String, _ close: String? = nil, escapes: Bool = true, multiline: Bool = false) {
            self.open = Array(open.utf16)
            self.close = Array((close ?? open).utf16)
            self.escapes = escapes
            self.multiline = multiline
        }
    }

    enum Special { case none, markup, markdown, diff, log, yaml, ini, dockerfile, makefile, css, json }

    struct Syntax {
        var line: [[UInt16]] = []
        var blocks: [([UInt16], [UInt16])] = []
        var nested = false
        var strings: [StringRule] = []
        var keywords = Set<String>(), types = Set<String>(), constants = Set<String>()
        var ignoreCase = false
        var preprocessor = false
        var sigils = Set<UInt16>()
        var special = Special.none
        var lifetimes = false
        var identExtra = Set<UInt16>()
        var atKeywords = false
    }

    static func words(_ s: String) -> Set<String> { Set(s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)) }

    static func sig(_ s: String) -> Set<UInt16> { Set(s.utf16) }

    static func u(_ s: String) -> [UInt16] { Array(s.utf16) }

    static let cLike = "if else for while do switch case default break continue return goto sizeof typedef struct union enum static const extern volatile register inline"
    static let quotes = [StringRule("\""), StringRule("'")]

    // MARK: language table

    static func syntax(for id: String) -> Syntax? {
        var s = Syntax()
        func cstyle() { s.line = [u("//")]; s.blocks = [(u("/*"), u("*/"))] }
        switch id {
        case "c", "chdr":
            cstyle(); s.strings = quotes; s.preprocessor = true
            s.keywords = words(cLike + " asm restrict _Atomic")
            s.types = words("int char short long float double void unsigned signed bool size_t ssize_t uint8_t uint16_t uint32_t uint64_t int8_t int16_t int32_t int64_t FILE")
            s.constants = words("NULL true false")
        case "cpp":
            cstyle(); s.strings = quotes; s.preprocessor = true
            s.keywords = words(cLike + " class public private protected virtual override final namespace using template typename new delete this try catch throw operator friend explicit constexpr noexcept auto decltype mutable nullptr_t static_cast dynamic_cast reinterpret_cast const_cast co_await co_return co_yield concept requires")
            s.types = words("int char short long float double void unsigned signed bool string vector map set size_t wchar_t uint8_t uint16_t uint32_t uint64_t int8_t int16_t int32_t int64_t")
            s.constants = words("nullptr NULL true false")
        case "c-sharp":
            cstyle(); s.strings = [StringRule("@\"", "\"", escapes: false, multiline: true), StringRule("\""), StringRule("'")]; s.preprocessor = true
            s.keywords = words("abstract as base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach goto if implicit in interface internal is lock namespace new operator out override params private protected public readonly ref return sealed sizeof stackalloc static struct switch this throw try typeof unchecked unsafe using virtual volatile while async await var record init get set yield where")
            s.types = words("bool byte char decimal double float int long object sbyte short string uint ulong ushort void dynamic String List Dictionary Task")
            s.constants = words("null true false")
        case "java":
            cstyle(); s.strings = [StringRule("\"\"\"", multiline: true), StringRule("\""), StringRule("'")]
            s.keywords = words("abstract assert break case catch class const continue default do else enum extends final finally for goto if implements import instanceof interface native new package private protected public return static strictfp super switch synchronized this throw throws transient try volatile while var record sealed permits yield")
            s.types = words("boolean byte char double float int long short void String Object Integer Long List Map Set")
            s.constants = words("null true false")
        case "kotlin":
            cstyle(); s.nested = true; s.strings = [StringRule("\"\"\"", multiline: true), StringRule("\""), StringRule("'")]
            s.keywords = words("as break class continue do else for fun if in interface is object package return super this throw try typealias val var when while by catch constructor delegate dynamic field file finally get import init param property receiver set setparam value where abstract actual annotation companion const crossinline data enum expect external final infix inline inner internal lateinit noinline open operator out override private protected public reified sealed suspend tailrec vararg")
            s.types = words("Int Long Short Byte Float Double Boolean Char String Unit Any Nothing List Map Set Array")
            s.constants = words("null true false")
        case "swift":
            cstyle(); s.nested = true; s.strings = [StringRule("\"\"\"", multiline: true), StringRule("\"")]; s.preprocessor = true
            s.keywords = words("associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while Any as await async is super self Self throws try some any actor nonisolated mutating nonmutating lazy final override required convenience weak unowned indirect")
            s.types = words("Int Int8 Int16 Int32 Int64 UInt UInt8 UInt16 UInt32 UInt64 Float Double Bool String Character Array Dictionary Set Optional Result Void Data Date URL")
            s.constants = words("nil true false")
            s.atKeywords = true
        case "go":
            s.line = [u("//")]; s.blocks = [(u("/*"), u("*/"))]; s.strings = [StringRule("`", escapes: false, multiline: true), StringRule("\""), StringRule("'")]
            s.keywords = words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var")
            s.types = words("bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any comparable")
            s.constants = words("nil true false iota")
        case "rust":
            cstyle(); s.nested = true; s.strings = [StringRule("\""), StringRule("'")]; s.lifetimes = true
            s.keywords = words("as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while union macro_rules")
            s.types = words("bool char f32 f64 i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize str String Vec Option Result Box Rc Arc HashMap HashSet BTreeMap")
            s.constants = words("None Some Ok Err true false")
            s.sigils = []
        case "js", "typescript":
            cstyle(); s.strings = [StringRule("`", multiline: true), StringRule("\""), StringRule("'")]
            s.keywords = words("async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield")
            s.types = words(id == "typescript" ? "any boolean never number object string symbol unknown void bigint interface type enum namespace declare abstract implements private protected public readonly keyof infer is as satisfies Array Promise Record Partial" : "Array Object Promise Map Set Symbol Number String Boolean Date Error JSON Math")
            s.constants = words("null undefined true false NaN Infinity")
            s.identExtra = sig("$")
        case "python", "python3":
            s.line = [u("#")]
            s.strings = [StringRule("\"\"\"", multiline: true), StringRule("'''", multiline: true), StringRule("\""), StringRule("'")]
            s.keywords = words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case")
            s.types = words("int float str bool list dict set tuple bytes object type complex frozenset range self cls")
            s.constants = words("None True False Ellipsis NotImplemented __name__ __main__")
            s.atKeywords = true
        case "ruby":
            s.line = [u("#")]; s.blocks = [(u("=begin"), u("=end"))]; s.strings = quotes + [StringRule("`")]
            s.keywords = words("alias and begin break case class def defined do else elsif end ensure for if in module next not or redo rescue retry return self super then undef unless until when while yield require require_relative include extend attr_accessor attr_reader attr_writer private public protected lambda proc puts")
            s.constants = words("nil true false")
            s.sigils = sig("@$")
        case "php":
            s.line = [u("//"), u("#")]; s.blocks = [(u("/*"), u("*/"))]; s.strings = quotes
            s.keywords = words("abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield")
            s.types = words("int float string bool array object mixed void null self parent iterable")
            s.constants = words("null true false TRUE FALSE NULL")
            s.sigils = sig("$"); s.ignoreCase = true
        case "lua":
            s.line = [u("--")]; s.blocks = [(u("--[["), u("]]"))]; s.strings = [StringRule("[[", "]]", escapes: false, multiline: true), StringRule("\""), StringRule("'")]
            s.keywords = words("and break do else elseif end for function goto if in local not or repeat return then until while")
            s.constants = words("nil true false")
        case "sh":
            s.line = [u("#")]; s.strings = [StringRule("\"", multiline: true), StringRule("'", escapes: false, multiline: true)]
            s.keywords = words("if then else elif fi for while until do done case esac in function select time return break continue exit export local readonly declare unset shift source alias echo cd eval exec set trap test read printf")
            s.constants = words("true false")
            s.sigils = sig("$")
        case "perl":
            s.line = [u("#")]; s.blocks = [(u("=pod"), u("=cut"))]; s.strings = quotes
            s.keywords = words("and cmp continue do else elsif eq exists for foreach ge gt if last le lt my ne next no not or our package print push redo require return shift sub unless until use while xor local defined delete die eval keys values sort map grep join split")
            s.constants = words("undef")
            s.sigils = sig("$@%")
        case "sql":
            s.line = [u("--")]; s.blocks = [(u("/*"), u("*/"))]; s.strings = [StringRule("'", escapes: false), StringRule("\"", escapes: false)]; s.ignoreCase = true
            s.keywords = words("select from where and or not in is as join inner outer left right full cross on group by having order limit offset union all distinct insert into values update set delete create alter drop table index view database schema primary key foreign references unique default check constraint if exists begin commit rollback transaction case when then else end like between asc desc with returning explain")
            s.types = words("int integer bigint smallint tinyint decimal numeric float real double varchar char text date time timestamp datetime boolean blob json uuid serial")
            s.constants = words("null true false")
        case "html", "xml", "xslt":
            s.special = .markup
        case "css", "scss", "less":
            s.blocks = [(u("/*"), u("*/"))]; if id != "css" { s.line = [u("//")] }
            s.strings = quotes; s.special = .css; s.atKeywords = true
            s.identExtra = sig("-")
        case "json":
            s.strings = [StringRule("\"")]; s.constants = words("true false null"); s.special = .json
        case "yaml":
            s.line = [u("#")]; s.strings = quotes; s.special = .yaml
            s.constants = words("true false null yes no on off True False Null ~")
        case "toml", "ini", "desktop":
            s.line = [u("#"), u(";")]; s.strings = quotes; s.special = .ini
            s.constants = words("true false")
        case "markdown", "rst":
            s.special = .markdown
        case "diff":
            s.special = .diff
        case "log":
            s.special = .log
        case "dockerfile":
            s.line = [u("#")]; s.strings = quotes; s.special = .dockerfile; s.sigils = sig("$")
        case "makefile":
            s.line = [u("#")]; s.strings = quotes; s.special = .makefile
            s.keywords = words("ifeq ifneq ifdef ifndef else endif include sinclude define endef export unexport override vpath")
        case "cmake":
            s.line = [u("#")]; s.strings = [StringRule("\"")]; s.ignoreCase = true
            s.keywords = words("if else elseif endif foreach endforeach while endwhile function endfunction macro endmacro set unset project add_executable add_library target_link_libraries include find_package option message return cmake_minimum_required")
            s.constants = words("true false on off")
            s.sigils = sig("$")
        case "latex":
            s.line = [u("%")]; s.atKeywords = true
        case "dart", "scala", "groovy", "objc":
            cstyle(); s.strings = quotes
            s.keywords = words("abstract as assert async await break case catch class const continue default do else enum extends final finally for if implements import in interface is new null override private protected public return static super switch this throw try typedef val var void while with yield def object trait lazy match sealed @interface @implementation @end @property self nil")
            s.constants = words("null true false nil YES NO")
        case "powershell":
            s.line = [u("#")]; s.blocks = [(u("<#"), u("#>"))]; s.strings = quotes; s.ignoreCase = true
            s.keywords = words("begin break catch class continue data do dynamicparam else elseif end exit filter finally for foreach from function if in param process return switch throw trap try until using var while")
            s.constants = words("true false null")
            s.sigils = sig("$")
        case "haskell":
            s.line = [u("--")]; s.blocks = [(u("{-"), u("-}"))]; s.nested = true; s.strings = [StringRule("\"")]
            s.keywords = words("case class data deriving do else if import in infix infixl infixr instance let module newtype of then type where")
        case "r":
            s.line = [u("#")]; s.strings = quotes
            s.keywords = words("if else repeat while function for in next break")
            s.constants = words("TRUE FALSE NULL NA Inf NaN")
        case "nix", "gitignore":
            s.line = [u("#")]; s.strings = quotes
        default:
            return nil
        }
        return s
    }

    public static func supports(_ id: String) -> Bool { syntax(for: id) != nil }

    // MARK: entry point

    /// Highlights `text` as language `id`. Unknown languages and plain text yield no tokens.
    public static func tokens(for id: String?, in text: String) -> [Token] {
        guard let id, let syn = syntax(for: id) else { return [] }
        let units = Array(text.utf16)
        var out = [Token]()
        out.reserveCapacity(units.count / 8)
        switch syn.special {
        case .markup: scanMarkup(units, &out)
        case .markdown: scanMarkdown(units, &out)
        case .diff: scanDiff(units, &out)
        case .log: scanLog(units, &out)
        default:
            scan(units, syn, &out)
            switch syn.special {
            case .yaml: yamlKeys(units, &out)
            case .ini: iniKeys(units, &out)
            case .json: jsonKeys(units, &out)
            case .dockerfile: dockerfileInstructions(units, &out)
            case .makefile: makefileTargets(units, &out)
            case .css: cssProperties(units, &out)
            default: break
            }
        }
        return out
    }

    // MARK: scanner

    @inline(__always) static func isIdentStart(_ c: UInt16) -> Bool { (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || c == 0x5F || c > 0x7F }
    @inline(__always) static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
    @inline(__always) static func isIdent(_ c: UInt16) -> Bool { isIdentStart(c) || isDigit(c) }
    @inline(__always) static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    @inline(__always) static func has(_ u: [UInt16], _ pat: [UInt16], at i: Int) -> Bool {
        guard !pat.isEmpty, i + pat.count <= u.count else { return false }
        var k = 0
        while k < pat.count { if u[i + k] != pat[k] { return false }; k += 1 }
        return true
    }

    static func endOfLine(_ u: [UInt16], from i: Int) -> Int {
        var j = i
        while j < u.count && u[j] != 0x0A { j += 1 }
        return j
    }

    static func onlySpaceBefore(_ u: [UInt16], _ i: Int) -> Bool {
        var j = i - 1
        while j >= 0 && u[j] != 0x0A { if u[j] != 0x20 && u[j] != 0x09 { return false }; j -= 1 }
        return true
    }

    static func scan(_ u: [UInt16], _ syn: Syntax, _ out: inout [Token]) {
        let n = u.count
        var i = 0
        func emit(_ s: Int, _ e: Int, _ k: TokenKind) { if e > s { out.append(Token(location: s, length: e - s, kind: k)) } }
        outer: while i < n {
            let c = u[i]
            if isSpace(c) { i += 1; continue }
            for (open, close) in syn.blocks where has(u, open, at: i) {
                var j = i + open.count
                var depth = 1
                while j < n {
                    if syn.nested && has(u, open, at: j) { depth += 1; j += open.count; continue }
                    if has(u, close, at: j) {
                        depth -= 1
                        j += close.count
                        if depth == 0 { break }
                        continue
                    }
                    j += 1
                }
                emit(i, min(j, n), .comment)
                i = min(j, n)
                continue outer
            }
            for lc in syn.line where has(u, lc, at: i) {
                // In shell and friends `#` only starts a comment after whitespace (not `$#` or `a#b`).
                if lc == [0x23], syn.special == .none, i > 0, !isSpace(u[i - 1]), syn.preprocessor == false, syn.sigils.contains(0x24) {
                    continue
                }
                let e = endOfLine(u, from: i)
                emit(i, e, .comment)
                i = e
                continue outer
            }
            if syn.preprocessor, c == 0x23, onlySpaceBefore(u, i) {
                var e = endOfLine(u, from: i)
                while e > i, e < n, u[e - 1] == 0x5C { e = endOfLine(u, from: e + 1) }  // line continuation
                emit(i, e, .preprocessor)
                i = e
                continue
            }
            for r in syn.strings where has(u, r.open, at: i) {
                if syn.lifetimes, r.open == [0x27] {
                    // 'a' and '\n' are characters; 'a (no closing quote) is a lifetime.
                    let isChar = (i + 2 < n && u[i + 1] != 0x5C && u[i + 2] == 0x27) || (i + 3 < n && u[i + 1] == 0x5C)
                    if !isChar {
                        var j = i + 1
                        while j < n, isIdent(u[j]) { j += 1 }
                        emit(i, j, .type)
                        i = max(j, i + 1)
                        continue outer
                    }
                }
                var j = i + r.open.count
                scanString: while j < n {
                    if r.escapes && u[j] == 0x5C { j += 2; continue }
                    if has(u, r.close, at: j) { j += r.close.count; break scanString }
                    if !r.multiline && u[j] == 0x0A { break scanString }
                    j += 1
                }
                emit(i, min(j, n), .string)
                i = min(j, n)
                continue outer
            }
            if isDigit(c) || (c == 0x2E && i + 1 < n && isDigit(u[i + 1]) && (i == 0 || !isIdent(u[i - 1]))) {
                var j = i + 1
                while j < n {
                    let d = u[j]
                    if isIdent(d) { j += 1 }
                    else if d == 0x2E, j + 1 < n, u[j + 1] != 0x2E, !isIdentStart(u[j + 1]) || isDigit(u[j + 1]) { j += 1 }
                    else if (d == 0x2B || d == 0x2D), (u[j - 1] == 0x65 || u[j - 1] == 0x45), j + 1 < n, isDigit(u[j + 1]) { j += 1 }
                    else { break }
                }
                emit(i, j, .number)
                i = j
                continue
            }
            if syn.sigils.contains(c), i + 1 < n, isIdentStart(u[i + 1]) || u[i + 1] == 0x7B || (c == 0x24 && isDigit(u[i + 1])) {
                var j = i + 1
                if u[j] == 0x7B {
                    while j < n, u[j] != 0x7D, u[j] != 0x0A { j += 1 }
                    j = min(j + 1, n)
                } else {
                    while j < n, isIdent(u[j]) { j += 1 }
                }
                emit(i, j, .variable)
                i = j
                continue
            }
            if syn.atKeywords, c == 0x40, i + 1 < n, isIdentStart(u[i + 1]) {
                var j = i + 1
                while j < n, isIdent(u[j]) || (syn.identExtra.contains(u[j])) { j += 1 }
                emit(i, j, .attribute)
                i = j
                continue
            }
            if isIdentStart(c) {
                var j = i + 1
                while j < n, isIdent(u[j]) || syn.identExtra.contains(u[j]) { j += 1 }
                if !syn.keywords.isEmpty || !syn.types.isEmpty || !syn.constants.isEmpty {
                    var w = String(decoding: u[i..<j], as: UTF16.self)
                    if syn.ignoreCase { w = w.lowercased() }
                    if syn.keywords.contains(w) { emit(i, j, .keyword) }
                    else if syn.types.contains(w) { emit(i, j, .type) }
                    else if syn.constants.contains(w) { emit(i, j, .constant) }
                    else if w.first?.isUppercase == true, w.count > 1, syn.special == .none, !syn.types.isEmpty, w.contains(where: \.isLowercase) { emit(i, j, .type) }
                }
                i = j
                continue
            }
            i += 1
        }
    }

    // MARK: line-based passes

    static func forEachLine(_ u: [UInt16], _ body: (_ start: Int, _ end: Int) -> Void) {
        var s = 0
        let n = u.count
        while s <= n {
            let e = endOfLine(u, from: s)
            body(s, e)
            s = e + 1
        }
    }

    static func yamlKeys(_ u: [UInt16], _ out: inout [Token]) {
        forEachLine(u) { s, e in
            var i = s
            while i < e, u[i] == 0x20 { i += 1 }
            if i < e, u[i] == 0x23 { return }
            if has(u, Array("---".utf16), at: i) || has(u, Array("...".utf16), at: i) { out.append(Token(location: i, length: 3, kind: .preprocessor)); return }
            while i + 1 < e, u[i] == 0x2D, u[i + 1] == 0x20 { i += 2; while i < e, u[i] == 0x20 { i += 1 } }
            let keyStart = i
            var inQuote: UInt16 = 0
            while i < e {
                let c = u[i]
                if inQuote != 0 { if c == inQuote { inQuote = 0 } }
                else if c == 0x22 || c == 0x27 { inQuote = c }
                else if c == 0x3A, i + 1 == e || u[i + 1] == 0x20 {
                    if i > keyStart { out.append(Token(location: keyStart, length: i - keyStart, kind: .key)) }
                    return
                } else if c == 0x23, i > keyStart, u[i - 1] == 0x20 { return }
                i += 1
            }
        }
    }

    static func iniKeys(_ u: [UInt16], _ out: inout [Token]) {
        forEachLine(u) { s, e in
            var i = s
            while i < e, u[i] == 0x20 || u[i] == 0x09 { i += 1 }
            guard i < e, u[i] != 0x23, u[i] != 0x3B else { return }
            if u[i] == 0x5B {
                out.append(Token(location: i, length: e - i, kind: .heading))
                return
            }
            var j = i
            while j < e, u[j] != 0x3D { j += 1 }
            if j < e, j > i {
                var k = j
                while k > i, u[k - 1] == 0x20 || u[k - 1] == 0x09 { k -= 1 }
                out.append(Token(location: i, length: k - i, kind: .key))
            }
        }
    }

    static func jsonKeys(_ u: [UInt16], _ out: inout [Token]) {
        for (idx, t) in out.enumerated() where t.kind == .string {
            var j = t.location + t.length
            while j < u.count, isSpace(u[j]) { j += 1 }
            if j < u.count, u[j] == 0x3A { out[idx].kind = .key }
        }
    }

    static func dockerfileInstructions(_ u: [UInt16], _ out: inout [Token]) {
        let instr = words("FROM RUN CMD LABEL MAINTAINER EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL AS")
        forEachLine(u) { s, e in
            var i = s
            while i < e, u[i] == 0x20 || u[i] == 0x09 { i += 1 }
            var j = i
            while j < e, isIdent(u[j]) { j += 1 }
            if j > i, instr.contains(String(decoding: u[i..<j], as: UTF16.self).uppercased()) { out.append(Token(location: i, length: j - i, kind: .keyword)) }
        }
    }

    static func makefileTargets(_ u: [UInt16], _ out: inout [Token]) {
        forEachLine(u) { s, e in
            guard s < e, u[s] != 0x09, u[s] != 0x20, u[s] != 0x23 else { return }
            var j = s
            while j < e, u[j] != 0x3A, u[j] != 0x3D, u[j] != 0x20 { j += 1 }
            if j < e, u[j] == 0x3A, j + 1 >= e || u[j + 1] != 0x3D, j > s { out.append(Token(location: s, length: j - s, kind: .type)) }
        }
        var i = 0
        while i + 1 < u.count {
            if u[i] == 0x24, u[i + 1] == 0x28 || u[i + 1] == 0x7B {
                let close: UInt16 = u[i + 1] == 0x28 ? 0x29 : 0x7D
                var j = i + 2
                while j < u.count, u[j] != close, u[j] != 0x0A { j += 1 }
                if j < u.count, u[j] == close { out.append(Token(location: i, length: j + 1 - i, kind: .variable)); i = j }
            }
            i += 1
        }
    }

    static func cssProperties(_ u: [UInt16], _ out: inout [Token]) {
        var depth = 0
        var i = 0
        let skip = Set(out.filter { $0.kind == .comment || $0.kind == .string }.map(\.location))
        while i < u.count {
            let c = u[i]
            if skip.contains(i) { i += (out.first { $0.location == i }?.length ?? 1); continue }
            if c == 0x7B { depth += 1 }
            else if c == 0x7D { depth = max(depth - 1, 0) }
            else if c == 0x23, i + 1 < u.count, (u[i + 1] >= 0x30 && u[i + 1] <= 0x39) || (u[i + 1] | 0x20 >= 0x61 && u[i + 1] | 0x20 <= 0x66) {
                var j = i + 1
                while j < u.count, isDigit(u[j]) || (u[j] | 0x20 >= 0x61 && u[j] | 0x20 <= 0x66) { j += 1 }
                if depth > 0, j - i - 1 >= 3, !(j < u.count && isIdent(u[j])) { out.append(Token(location: i, length: j - i, kind: .number)) }
                i = j
                continue
            } else if depth > 0, isIdentStart(c) || c == 0x2D {
                var j = i
                while j < u.count, isIdent(u[j]) || u[j] == 0x2D { j += 1 }
                var k = j
                while k < u.count, u[k] == 0x20 { k += 1 }
                if k < u.count, u[k] == 0x3A, k + 1 < u.count, u[k + 1] != 0x3A, j > i { out.append(Token(location: i, length: j - i, kind: .key)) }
                i = j
                continue
            }
            i += 1
        }
    }

    static func scanMarkup(_ u: [UInt16], _ out: inout [Token]) {
        let n = u.count
        var i = 0
        let commentOpen = Array("<!--".utf16), commentClose = Array("-->".utf16)
        let cdataOpen = Array("<![CDATA[".utf16), cdataClose = Array("]]>".utf16)
        while i < n {
            guard u[i] == 0x3C else { i += 1; continue }
            if has(u, commentOpen, at: i) || has(u, cdataOpen, at: i) {
                let isComment = has(u, commentOpen, at: i)
                let close = isComment ? commentClose : cdataClose
                var j = i + 4
                while j < n, !has(u, close, at: j) { j += 1 }
                j = min(j + close.count, n)
                out.append(Token(location: i, length: j - i, kind: isComment ? .comment : .string))
                i = j
                continue
            }
            var j = i + 1
            if j < n, u[j] == 0x2F || u[j] == 0x3F || u[j] == 0x21 { j += 1 }
            guard j < n, isIdentStart(u[j]) || u[j - 1] == 0x21 else { i += 1; continue }
            while j < n, isIdent(u[j]) || u[j] == 0x3A || u[j] == 0x2D || u[j] == 0x2E { j += 1 }
            out.append(Token(location: i, length: j - i, kind: .tag))
            // Attributes up to the closing `>`.
            while j < n, u[j] != 0x3E {
                if u[j] == 0x22 || u[j] == 0x27 {
                    let q = u[j]
                    var k = j + 1
                    while k < n, u[k] != q { k += 1 }
                    k = min(k + 1, n)
                    out.append(Token(location: j, length: k - j, kind: .string))
                    j = k
                } else if isIdentStart(u[j]) {
                    var k = j
                    while k < n, isIdent(u[k]) || u[k] == 0x2D || u[k] == 0x3A || u[k] == 0x2E { k += 1 }
                    out.append(Token(location: j, length: k - j, kind: .attribute))
                    j = k
                } else {
                    j += 1
                }
            }
            if j < n {
                let start = (j > 0 && u[j - 1] == 0x2F) || (j > 0 && u[j - 1] == 0x3F) ? j - 1 : j
                out.append(Token(location: start, length: j + 1 - start, kind: .tag))
                j += 1
            }
            i = j
        }
    }

    static func scanMarkdown(_ u: [UInt16], _ out: inout [Token]) {
        var inFence = false
        forEachLine(u) { s, e in
            guard e > s else { return }
            var i = s
            while i < e, u[i] == 0x20 { i += 1 }
            let fence = Array("```".utf16), tilde = Array("~~~".utf16)
            if has(u, fence, at: i) || has(u, tilde, at: i) {
                inFence.toggle()
                out.append(Token(location: s, length: e - s, kind: .string))
                return
            }
            if inFence { out.append(Token(location: s, length: e - s, kind: .string)); return }
            if u[i] == 0x23 {
                var h = i
                while h < e, u[h] == 0x23 { h += 1 }
                if h - i <= 6, h == e || u[h] == 0x20 { out.append(Token(location: s, length: e - s, kind: .heading)); return }
            }
            if u[i] == 0x3E { out.append(Token(location: i, length: e - i, kind: .comment)); return }
            if (u[i] == 0x2D || u[i] == 0x2A || u[i] == 0x2B), i + 1 < e, u[i + 1] == 0x20 {
                out.append(Token(location: i, length: 1, kind: .keyword))
            } else {
                var d = i
                while d < e, isDigit(u[d]) { d += 1 }
                if d > i, d + 1 < e, u[d] == 0x2E, u[d + 1] == 0x20 { out.append(Token(location: i, length: d + 1 - i, kind: .keyword)) }
            }
            // Inline code and links.
            var k = i
            while k < e {
                if u[k] == 0x60 {
                    var j = k + 1
                    while j < e, u[j] != 0x60 { j += 1 }
                    if j < e { out.append(Token(location: k, length: j + 1 - k, kind: .string)); k = j }
                } else if u[k] == 0x5D, k + 1 < e, u[k + 1] == 0x28 {
                    var j = k + 2
                    while j < e, u[j] != 0x29 { j += 1 }
                    if j < e { out.append(Token(location: k + 1, length: j + 1 - (k + 1), kind: .tag)); k = j }
                }
                k += 1
            }
        }
    }

    static func scanDiff(_ u: [UInt16], _ out: inout [Token]) {
        forEachLine(u) { s, e in
            guard e > s else { return }
            let c = u[s]
            let kind: TokenKind?
            if has(u, Array("+++".utf16), at: s) || has(u, Array("---".utf16), at: s) || has(u, Array("diff ".utf16), at: s) || has(u, Array("index ".utf16), at: s) { kind = .heading }
            else if c == 0x40, has(u, Array("@@".utf16), at: s) { kind = .keyword }
            else if c == 0x2B { kind = .added }
            else if c == 0x2D { kind = .removed }
            else { kind = nil }
            if let kind { out.append(Token(location: s, length: e - s, kind: kind)) }
        }
    }

    static func scanLog(_ u: [UInt16], _ out: inout [Token]) {
        let levels: [String: TokenKind] = [
            "ERROR": .removed, "FATAL": .removed, "CRITICAL": .removed, "SEVERE": .removed,
            "WARN": .constant, "WARNING": .constant, "INFO": .added, "NOTICE": .added, "DEBUG": .comment, "TRACE": .comment,
        ]
        var i = 0
        let n = u.count
        while i < n {
            if isDigit(u[i]), i == 0 || !isIdent(u[i - 1]) {
                var j = i
                while j < n, isDigit(u[j]) || u[j] == 0x2D || u[j] == 0x3A || u[j] == 0x2E || u[j] == 0x2F || u[j] == 0x54 || u[j] == 0x5A { j += 1 }
                if j - i >= 8 { out.append(Token(location: i, length: j - i, kind: .number)) }
                i = max(j, i + 1)
            } else if isIdentStart(u[i]) {
                var j = i
                while j < n, isIdent(u[j]) { j += 1 }
                if let k = levels[String(decoding: u[i..<j], as: UTF16.self).uppercased()] { out.append(Token(location: i, length: j - i, kind: k)) }
                i = j
            } else {
                i += 1
            }
        }
    }
}
