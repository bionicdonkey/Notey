import AppKit
import NoteyCore

/// User preferences, kept in UserDefaults so SwiftUI's @AppStorage and this class see the same
/// values. Views observe `UserDefaults.didChangeNotification` and re-read what they show.
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    enum Key {
        static let fontName = "fontName", fontSize = "fontSize", indentWidth = "indentWidth"
        static let insertSpaces = "insertSpaces", autoIndent = "autoIndent", wordWrap = "wordWrap"
        static let lineNumbers = "lineNumbers", highlightLine = "highlightLine", cutLine = "cutLine"
        static let ensureFinalNewline = "ensureFinalNewline", rememberSession = "rememberSession"
        static let defaultEncoding = "defaultEncoding", defaultLineEnding = "defaultLineEnding"
        static let defaultBOM = "defaultBOM", zoom = "zoom", appearance = "appearance"
        static let dateFormat = "dateFormat", rightMargin = "rightMargin", syntaxHighlighting = "syntaxHighlighting"
        static let showWhitespace = "showWhitespace", minimap = "minimap"
    }

    init() {
        d.register(defaults: [
            Key.fontName: "", Key.fontSize: 13.0, Key.indentWidth: 4, Key.insertSpaces: true,
            Key.autoIndent: true, Key.wordWrap: false, Key.lineNumbers: true, Key.highlightLine: true,
            Key.cutLine: true, Key.ensureFinalNewline: false, Key.rememberSession: true,
            Key.defaultEncoding: "UTF-8", Key.defaultLineEnding: "lf", Key.defaultBOM: false,
            Key.zoom: 1.0, Key.appearance: "system", Key.dateFormat: "yyyy-MM-dd'T'HH:mm:ss",
            Key.rightMargin: 0, Key.syntaxHighlighting: true, Key.showWhitespace: false,
        ])
    }

    var fontName: String { get { d.string(forKey: Key.fontName) ?? "" } set { d.set(newValue, forKey: Key.fontName) } }
    var fontSize: Double { get { d.double(forKey: Key.fontSize) } set { d.set(newValue, forKey: Key.fontSize) } }
    var indentWidth: Int { get { min(max(d.integer(forKey: Key.indentWidth), 1), 16) } set { d.set(newValue, forKey: Key.indentWidth) } }
    var insertSpaces: Bool { get { d.bool(forKey: Key.insertSpaces) } set { d.set(newValue, forKey: Key.insertSpaces) } }
    var autoIndent: Bool { get { d.bool(forKey: Key.autoIndent) } set { d.set(newValue, forKey: Key.autoIndent) } }
    var wordWrap: Bool { get { d.bool(forKey: Key.wordWrap) } set { d.set(newValue, forKey: Key.wordWrap) } }
    var lineNumbers: Bool { get { d.bool(forKey: Key.lineNumbers) } set { d.set(newValue, forKey: Key.lineNumbers) } }
    var highlightLine: Bool { get { d.bool(forKey: Key.highlightLine) } set { d.set(newValue, forKey: Key.highlightLine) } }
    var cutLine: Bool { get { d.bool(forKey: Key.cutLine) } set { d.set(newValue, forKey: Key.cutLine) } }
    var ensureFinalNewline: Bool { get { d.bool(forKey: Key.ensureFinalNewline) } set { d.set(newValue, forKey: Key.ensureFinalNewline) } }
    var rememberSession: Bool { get { d.bool(forKey: Key.rememberSession) } set { d.set(newValue, forKey: Key.rememberSession) } }
    var syntaxHighlighting: Bool { get { d.bool(forKey: Key.syntaxHighlighting) } set { d.set(newValue, forKey: Key.syntaxHighlighting) } }
    var defaultBOM: Bool { get { d.bool(forKey: Key.defaultBOM) } set { d.set(newValue, forKey: Key.defaultBOM) } }
    var dateFormat: String { get { d.string(forKey: Key.dateFormat) ?? "" } set { d.set(newValue, forKey: Key.dateFormat) } }
    var rightMargin: Int { get { d.integer(forKey: Key.rightMargin) } set { d.set(newValue, forKey: Key.rightMargin) } }
    var appearance: String { get { d.string(forKey: Key.appearance) ?? "system" } set { d.set(newValue, forKey: Key.appearance) } }

    var zoom: Double {
        get { min(max(d.double(forKey: Key.zoom), 0.5), 4.0) }
        set { d.set(min(max(newValue, 0.5), 4.0), forKey: Key.zoom) }
    }

    var defaultEncoding: TextEncoding {
        get { TextEncoding(name: d.string(forKey: Key.defaultEncoding) ?? "UTF-8") ?? .utf8 }
        set { d.set(newValue.name, forKey: Key.defaultEncoding) }
    }

    var defaultLineEnding: LineEnding {
        get { LineEnding(rawValue: d.string(forKey: Key.defaultLineEnding) ?? "lf") ?? .lf }
        set { d.set(newValue.rawValue, forKey: Key.defaultLineEnding) }
    }

    var indentStyle: IndentStyle { insertSpaces ? .spaces(indentWidth) : .tabs }

    /// The editor font at the current zoom: the chosen family, else the system monospaced font.
    func editorFont() -> NSFont {
        let size = CGFloat(fontSize * zoom)
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: size) { return f }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func applyAppearance() {
        switch appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
