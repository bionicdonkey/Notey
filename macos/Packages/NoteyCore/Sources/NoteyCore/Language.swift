import Foundation

/// Language guessing from the file name, shebang and editor modelines. Language ids are the
/// GtkSourceView ids the Linux app uses, so a session or setting means the same on both.
public enum Languages {
    static func byFileName(_ name: String) -> String? {
        switch name {
        case "Makefile", "makefile", "GNUmakefile": return "makefile"
        case "Dockerfile", "Containerfile": return "dockerfile"
        case "CMakeLists.txt": return "cmake"
        case ".bashrc", ".bash_profile", ".bash_aliases", ".profile", ".zshrc", ".zprofile", "PKGBUILD": return "sh"
        case ".gitignore", ".dockerignore", ".gitattributes": return "gitignore"
        case "Gemfile", "Rakefile": return "ruby"
        default: return nil
        }
    }

    /// Maps an interpreter, vim filetype or emacs mode name to a language id.
    static func byName(_ raw: String) -> String? {
        let name = raw.lowercased()
        var base = Substring(name)
        while let l = base.last, l.isASCII && l.isNumber || l == "." { base = base.dropLast() }
        switch base {
        case "python": return name.hasPrefix("python2") ? "python" : "python3"
        case "sh", "bash", "zsh", "dash", "ksh", "shell-script": return "sh"
        case "perl": return "perl"
        case "ruby": return "ruby"
        case "node", "nodejs", "javascript", "js": return "js"
        case "typescript", "ts": return "typescript"
        case "php": return "php"
        case "lua": return "lua"
        case "c": return "c"
        case "cpp", "c++": return "cpp"
        case "rust": return "rust"
        case "go": return "go"
        case "java": return "java"
        case "yaml": return "yaml"
        case "json": return "json"
        case "markdown", "md": return "markdown"
        case "html": return "html"
        case "xml": return "xml"
        case "css": return "css"
        case "sql": return "sql"
        case "make", "makefile": return "makefile"
        case "dockerfile": return "dockerfile"
        case "toml": return "toml"
        default: return nil
        }
    }

    static func byShebang(_ firstLine: String) -> String? {
        guard firstLine.hasPrefix("#!") else { return nil }
        let words = firstLine.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let first = words.first, var prog = first.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) else { return nil }
        if prog == "env" {
            // `env -S python3 -u` and `env VAR=1 python3`: take the first plain word.
            guard let p = words.dropFirst().first(where: { !$0.hasPrefix("-") && !$0.contains("=") }) else { return nil }
            prog = p
        }
        return byName(prog)
    }

    static func takeWord(_ s: Substring) -> String {
        String(s.prefix { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" })
    }

    static func byModeline(_ text: String) -> String? {
        let lower = text.lowercased()
        for key in ["ft=", "filetype=", "syntax="] {
            if let r = lower.range(of: key) {
                let before = lower[..<r.lowerBound]
                if before.contains("vim:") || before.contains("vi:") || before.contains("ex:") {
                    if let id = byName(takeWord(lower[r.upperBound...])) { return id }
                }
            }
        }
        if let open = lower.range(of: "-*-") {
            let inner = lower[open.upperBound...]
            if let close = inner.range(of: "-*-") {
                let body = inner[..<close.lowerBound]
                if let m = body.range(of: "mode:") {
                    return byName(takeWord(body[m.upperBound...].drop { $0 == " " || $0 == "\t" }))
                }
                return byName(body.trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    /// `head` and `tail` are the first and last few lines of the file.
    public static func fallbackLanguage(fileName: String?, head: String, tail: String) -> String? {
        if let n = fileName, let id = byFileName(n) { return id }
        let headLines = head.noteyLines
        if let first = headLines.first, let id = byShebang(first) { return id }
        let candidates = headLines.prefix(5) + tail.noteyLines.reversed().prefix(5)
        for c in candidates { if let id = byModeline(c) { return id } }
        return nil
    }
}

extension Languages {
    /// Language ids and their menu names, in the order the status-bar picker shows them.
    public static let all: [(id: String, name: String)] = [
        ("plain", "Plain Text"), ("c", "C"), ("chdr", "C Header"), ("cpp", "C++"), ("c-sharp", "C#"),
        ("cmake", "CMake"), ("css", "CSS"), ("dart", "Dart"), ("diff", "Diff"), ("dockerfile", "Dockerfile"),
        ("go", "Go"), ("groovy", "Groovy"), ("haskell", "Haskell"), ("html", "HTML"), ("ini", "INI"),
        ("desktop", "Desktop Entry"), ("java", "Java"), ("js", "JavaScript"), ("json", "JSON"),
        ("kotlin", "Kotlin"), ("latex", "LaTeX"), ("less", "Less"), ("log", "Log"), ("lua", "Lua"),
        ("makefile", "Makefile"), ("markdown", "Markdown"), ("nix", "Nix"), ("objc", "Objective-C"),
        ("perl", "Perl"), ("php", "PHP"), ("powershell", "PowerShell"), ("python3", "Python"),
        ("r", "R"), ("rst", "reStructuredText"), ("ruby", "Ruby"), ("rust", "Rust"), ("scala", "Scala"),
        ("scss", "SCSS"), ("sh", "Shell"), ("sql", "SQL"), ("swift", "Swift"), ("toml", "TOML"),
        ("typescript", "TypeScript"), ("xml", "XML"), ("yaml", "YAML"), ("gitignore", "Ignore File"),
    ]

    public static func displayName(_ id: String?) -> String {
        guard let id else { return "Plain Text" }
        return all.first { $0.id == id }?.name ?? id
    }

    static let extensions: [String: String] = [
        "rs": "rust", "c": "c", "h": "chdr", "cpp": "cpp", "cc": "cpp", "cxx": "cpp", "hpp": "cpp", "hh": "cpp",
        "hxx": "cpp", "cs": "c-sharp", "go": "go", "java": "java", "kt": "kotlin", "kts": "kotlin",
        "swift": "swift", "js": "js", "mjs": "js", "cjs": "js", "jsx": "js", "ts": "typescript",
        "tsx": "typescript", "py": "python3", "pyw": "python3", "rb": "ruby", "php": "php", "lua": "lua",
        "sh": "sh", "bash": "sh", "zsh": "sh", "pl": "perl", "pm": "perl", "sql": "sql", "html": "html",
        "htm": "html", "xhtml": "html", "css": "css", "scss": "scss", "less": "less", "xml": "xml",
        "svg": "xml", "xsl": "xml", "xslt": "xml", "plist": "xml", "json": "json", "jsonc": "json",
        "yaml": "yaml", "yml": "yaml", "toml": "toml", "ini": "ini", "cfg": "ini", "conf": "ini",
        "desktop": "desktop", "md": "markdown", "markdown": "markdown", "rst": "rst", "tex": "latex",
        "diff": "diff", "patch": "diff", "log": "log", "mk": "makefile", "cmake": "cmake", "dart": "dart",
        "scala": "scala", "groovy": "groovy", "r": "r", "ps1": "powershell", "nix": "nix", "hs": "haskell",
        "m": "objc", "mm": "objc",
    ]

    /// The language for a file name by extension, then by the fallbacks (name, shebang, modeline).
    public static func guess(fileName: String?, head: String, tail: String) -> String? {
        if let n = fileName {
            let ext = (n as NSString).pathExtension.lowercased()
            if !ext.isEmpty, let id = extensions[ext] { return id }
        }
        return fallbackLanguage(fileName: fileName, head: head, tail: tail)
    }
}
