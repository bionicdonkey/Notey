import Foundation

public struct CommentSyntax: Equatable, Sendable {
    public var line: String?
    public var block: (open: String, close: String)?

    public init(line: String? = nil, block: (open: String, close: String)? = nil) {
        self.line = line
        self.block = block
    }

    public var isEmpty: Bool { line == nil && block == nil }

    public static func == (a: CommentSyntax, b: CommentSyntax) -> Bool {
        a.line == b.line && a.block?.open == b.block?.open && a.block?.close == b.block?.close
    }
}

/// Toggle line and block comments. Pure string transforms; the editor passes the text of the
/// touched lines (or the selection) and replaces it with the result.
public enum Comments {
    /// Comment syntax by language id. `Some(empty)` means "this language has no comments".
    public static func syntax(forLanguage id: String?) -> CommentSyntax {
        guard let id else { return CommentSyntax() }
        func line(_ m: String) -> CommentSyntax { CommentSyntax(line: m) }
        func block(_ a: String, _ b: String) -> CommentSyntax { CommentSyntax(block: (a, b)) }
        switch id {
        case "rust", "c", "cpp", "chdr", "c-sharp", "go", "java", "kotlin", "swift", "js", "typescript",
             "scala", "dart", "groovy", "objc", "php":
            return line("//")
        case "python", "python3", "ruby", "perl", "sh", "yaml", "toml", "dockerfile", "cmake", "makefile",
             "desktop", "r", "powershell", "nix", "gitignore":
            return line("#")
        case "lua", "sql", "haskell": return line("--")
        case "ini": return line(";")
        case "latex", "bibtex": return line("%")
        case "html", "xml", "markdown", "xslt": return block("<!--", "-->")
        case "css", "scss", "less": return block("/*", "*/")
        default: return CommentSyntax()
        }
    }

    enum Marker {
        case line(String)
        case wrap(String, String)
    }

    static func split(_ l: String) -> (lead: String, body: String) {
        let lead = l.unicodeScalars.prefix { TextOps.isSpace($0) }
        return (String(lead), String(l.unicodeScalars.dropFirst(lead.count)))
    }

    static func isCommented(_ l: String, _ m: Marker) -> Bool {
        let body = split(l).body
        switch m {
        case .line(let p):
            guard body.hasPrefix(p) else { return false }
            let rest = body.unicodeScalars.dropFirst(p.unicodeScalars.count)
            // `///` and `//!` are doc comments, not something this command put there.
            if p == "//" { return rest.first != "/" && rest.first != "!" }
            return true
        case .wrap(let a, let b):
            let t = TextOps.trimEnd(body)
            return t.unicodeScalars.count >= a.unicodeScalars.count + b.unicodeScalars.count && t.hasPrefix(a) && t.hasSuffix(b)
        }
    }

    static func uncomment(_ l: String, _ m: Marker) -> String {
        let (lead, body) = split(l)
        switch m {
        case .line(let p):
            var rest = String(body.unicodeScalars.dropFirst(p.unicodeScalars.count))
            if rest.hasPrefix(" ") { rest = String(rest.unicodeScalars.dropFirst()) }
            return lead + rest
        case .wrap(let a, let b):
            let trimmed = TextOps.trimEnd(body)
            let tail = String(body.unicodeScalars.dropFirst(trimmed.unicodeScalars.count))
            var inner = String(trimmed.unicodeScalars.dropFirst(a.unicodeScalars.count).dropLast(b.unicodeScalars.count))
            if inner.hasPrefix(" ") { inner = String(inner.unicodeScalars.dropFirst()) }
            if inner.hasSuffix(" ") { inner = String(inner.unicodeScalars.dropLast()) }
            return lead + inner + tail
        }
    }

    static func toggleLines(_ text: String, _ m: Marker) -> String {
        let lines = text.noteyLines
        let live = lines.filter { !TextOps.isBlank($0) }
        if live.isEmpty { return text }
        if live.allSatisfy({ isCommented($0, m) }) {
            return lines.map { TextOps.isBlank($0) ? $0 : uncomment($0, m) }.joined(separator: "\n")
        }
        // Comment at the shallowest indentation so the block stays aligned.
        let col = live.map { split($0).lead.unicodeScalars.count }.min() ?? 0
        return lines.map { l -> String in
            if TextOps.isBlank(l) { return l }
            let s = Array(l.unicodeScalars)
            let lead = String(String.UnicodeScalarView(s[..<min(col, s.count)]))
            let rest = String(String.UnicodeScalarView(s[min(col, s.count)...]))
            switch m {
            case .line(let p): return "\(lead)\(p) \(rest)"
            case .wrap(let a, let b):
                let body = TextOps.trimEnd(rest)
                let tail = String(rest.unicodeScalars.dropFirst(body.unicodeScalars.count))
                return "\(lead)\(a) \(body) \(b)\(tail)"
            }
        }.joined(separator: "\n")
    }

    /// Whether every non-blank line is already commented: true all, false not all, nil when there
    /// is nothing to comment or the language has no comment syntax.
    public static func lineCommentState(_ text: String, _ syntax: CommentSyntax) -> Bool? {
        let m: Marker
        if let p = syntax.line { m = .line(p) } else if let b = syntax.block { m = .wrap(b.open, b.close) } else { return nil }
        let live = text.noteyLines.filter { !TextOps.isBlank($0) }
        if live.isEmpty { return nil }
        return live.allSatisfy { isCommented($0, m) }
    }

    /// The "toggle comment" command: the line marker when the language has one, otherwise each
    /// line wrapped in the block markers. Nil: no comment syntax.
    public static func toggleLineComment(_ text: String, _ syntax: CommentSyntax) -> String? {
        if let p = syntax.line { return toggleLines(text, .line(p)) }
        if let b = syntax.block { return toggleLines(text, .wrap(b.open, b.close)) }
        return nil
    }

    /// The "block comment" command: wraps the whole text once, or unwraps it. Nil: no block comment.
    public static func toggleBlockComment(_ text: String, _ syntax: CommentSyntax) -> String? {
        guard let (a, b) = syntax.block else { return nil }
        let (lead, rest) = split(text)
        let body = TextOps.trimEnd(rest)
        let tail = String(rest.unicodeScalars.dropFirst(body.unicodeScalars.count))
        if body.isEmpty { return text }
        if isCommented(body, .wrap(a, b)) { return uncomment(text, .wrap(a, b)) }
        return "\(lead)\(a) \(body) \(b)\(tail)"
    }
}
