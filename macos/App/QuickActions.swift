import AppKit

/// One button that can sit on the toolbar. The toolbar is NSToolbar's own customisable one, so the
/// user rearranges it with View ▸ Customize Toolbar… (drag items in and out, add spaces) and macOS
/// remembers the arrangement.
struct QuickAction {
    enum Kind {
        /// Sent down the responder chain (the text view answers).
        case responder(Selector)
        /// Answered by the window controller.
        case controller(Selector)
        /// A line or case operation.
        case line(EditorWindowController.LineOp)
    }

    let id: String
    let label: String
    let tip: String
    /// An SF Symbol name, or nil to draw `glyph` instead.
    let symbol: String?
    let glyph: String
    let kind: Kind

    init(_ id: String, _ label: String, _ tip: String? = nil, symbol: String?, glyph: String = "", _ kind: Kind) {
        self.id = id
        self.label = label
        self.tip = tip ?? label
        self.symbol = symbol
        self.glyph = glyph
        self.kind = kind
    }
}

enum QuickActions {
    static let all: [QuickAction] = [
        QuickAction("new", "New Tab", "New tab (⌘T)", symbol: "plus", .controller(#selector(EditorWindowController.newTab(_:)))),
        QuickAction("open", "Open", "Open… (⌘O)", symbol: "folder", .controller(#selector(EditorWindowController.openDocument(_:)))),
        QuickAction("save", "Save", "Save (⌘S)", symbol: "square.and.arrow.down", .controller(#selector(EditorWindowController.saveDocument(_:)))),
        QuickAction("save-all", "Save All", "Save all", symbol: "square.and.arrow.down.on.square", .controller(#selector(EditorWindowController.saveAllDocuments(_:)))),
        QuickAction("undo", "Undo", "Undo (⌘Z)", symbol: "arrow.uturn.backward", .controller(#selector(EditorWindowController.undoEdit(_:)))),
        QuickAction("redo", "Redo", "Redo (⇧⌘Z)", symbol: "arrow.uturn.forward", .controller(#selector(EditorWindowController.redoEdit(_:)))),
        QuickAction("cut", "Cut", "Cut (⌘X)", symbol: "scissors", .responder(#selector(NSText.cut(_:)))),
        QuickAction("copy", "Copy", "Copy (⌘C)", symbol: "doc.on.doc", .responder(#selector(NSText.copy(_:)))),
        QuickAction("paste", "Paste", "Paste (⌘V)", symbol: "doc.on.clipboard", .responder(#selector(NSText.paste(_:)))),
        QuickAction("comment", "Comment", "Toggle comment on the selected lines (⌘/)", symbol: nil, glyph: "//", .controller(#selector(EditorWindowController.toggleComment(_:)))),
        QuickAction("indent", "Indent", "Indent the selected lines (Tab)", symbol: "increase.indent", .responder(#selector(NSTextView.insertTab(_:)))),
        QuickAction("unindent", "Unindent", "Unindent the selected lines (⇧Tab)", symbol: "decrease.indent", .responder(#selector(NSTextView.insertBacktab(_:)))),
        QuickAction("find", "Find", "Find (⌘F)", symbol: "magnifyingglass", .controller(#selector(EditorWindowController.showFind(_:)))),
        QuickAction("replace", "Replace", "Find and replace (⌥⌘F)", symbol: "text.magnifyingglass", .controller(#selector(EditorWindowController.showReplace(_:)))),
        QuickAction("goto", "Go to Line", "Go to line (⌘L)", symbol: "arrow.right.to.line", .controller(#selector(EditorWindowController.goToLine(_:)))),
        QuickAction("duplicate", "Duplicate Line", symbol: "plus.square.on.square", .line(.duplicate)),
        QuickAction("delete-line", "Delete Line", symbol: "trash", .line(.delete)),
        QuickAction("sort", "Sort Lines", "Sort lines ascending", symbol: "arrow.up.arrow.down", .line(.sortAsc)),
        QuickAction("upper", "UPPERCASE", symbol: "textformat.size.larger", .line(.upper)),
        QuickAction("lower", "lowercase", symbol: "textformat.size.smaller", .line(.lower)),
        QuickAction("wrap", "Word Wrap", "Word wrap (⌥Z)", symbol: "arrow.turn.down.left", .controller(#selector(EditorWindowController.toggleWordWrap(_:)))),
        QuickAction("zoom-in", "Zoom In", "Zoom in (⌘+)", symbol: "plus.magnifyingglass", .controller(#selector(EditorWindowController.zoomIn(_:)))),
        QuickAction("zoom-out", "Zoom Out", "Zoom out (⌘−)", symbol: "minus.magnifyingglass", .controller(#selector(EditorWindowController.zoomOut(_:)))),
        QuickAction("reload", "Reload", "Reload from disk", symbol: "arrow.clockwise", .controller(#selector(EditorWindowController.reloadFromDisk(_:)))),
    ]

    /// The same starting set as the Linux app.
    static let defaultIDs: [NSToolbarItem.Identifier] = [
        .init("undo"), .init("redo"), .space, .init("cut"), .init("copy"), .init("paste"), .space,
        .init("comment"), .init("indent"), .init("unindent"), .space, .init("find"), .init("replace"),
    ]

    static var allowedIDs: [NSToolbarItem.Identifier] { all.map { .init($0.id) } + [.space, .flexibleSpace] }

    static func action(for id: NSToolbarItem.Identifier) -> QuickAction? { all.first { $0.id == id.rawValue } }

    /// The button's picture: the SF Symbol, or the glyph drawn as a template image.
    static func image(for a: QuickAction) -> NSImage? {
        if let s = a.symbol { return NSImage(systemSymbolName: s, accessibilityDescription: a.label) }
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
        let text = NSAttributedString(string: a.glyph, attributes: [.font: font, .foregroundColor: NSColor.black])
        let size = NSSize(width: ceil(text.size().width) + 2, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            text.draw(at: NSPoint(x: (rect.width - text.size().width) / 2, y: (rect.height - text.size().height) / 2))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = a.label
        return image
    }
}
