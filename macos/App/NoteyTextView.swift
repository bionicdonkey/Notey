import AppKit
import NoteyCore

/// The editing surface. Plain text only; the behaviours the spec asks for beyond NSTextView's
/// own: auto-indent, indent units, cut/copy of the current line, `\n`-only paste.
final class NoteyTextView: NSTextView {
    var settings = Settings.shared
    /// Set by the pane; asked before every insert that should be refused (read-only tabs).
    var isReadOnlyTab = false
    var drawCurrentLine = true
    /// Esc: lets the window close the find bar. Returns whether it handled the key.
    var onEscape: (() -> Bool)?
    /// This tab's indentation (detected or chosen); nil follows the preferences.
    var indentOverride: IndentStyle?
    var indentStyle: IndentStyle { indentOverride ?? settings.indentStyle }

    override var isEditable: Bool {
        get { super.isEditable && !isReadOnlyTab }
        set { super.isEditable = newValue }
    }

    override func cancelOperation(_ sender: Any?) {
        if onEscape?() == true { return }
        super.cancelOperation(sender)
    }

    // MARK: replacing text as one undo step

    func replace(_ range: NSRange, with s: String, selecting: NSRange? = nil) {
        guard isEditable, shouldChangeText(in: range, replacementString: s) else { return }
        textStorage?.replaceCharacters(in: range, with: s)
        didChangeText()
        if let sel = selecting { setSelectedRange(sel) }
    }

    var ns: NSString { string as NSString }

    /// The whole lines touched by the selection, without the final newline. A selection that
    /// ends right after a newline does not touch the next line.
    func selectedLinesRange() -> NSRange {
        let sel = selectedRange()
        var effective = sel
        if sel.length > 0, ns.character(at: NSMaxRange(sel) - 1) == 0x0A { effective.length -= 1 }
        var r = ns.lineRange(for: effective)
        if r.length > 0, ns.character(at: NSMaxRange(r) - 1) == 0x0A { r.length -= 1 }
        return r
    }

    // MARK: enter, tab

    override func insertNewline(_ sender: Any?) {
        guard settings.autoIndent else { return super.insertNewline(sender) }
        let sel = selectedRange()
        let line = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        var lead = ""
        var i = line.location
        while i < sel.location {
            let c = ns.character(at: i)
            if c == 0x20 || c == 0x09 { lead.unicodeScalars.append(Unicode.Scalar(c)!) } else { break }
            i += 1
        }
        insertText("\n" + lead, replacementRange: sel)
    }

    override func insertTab(_ sender: Any?) {
        let sel = selectedRange()
        let multiline = sel.length > 0 && ns.substring(with: sel).contains("\n")
        if multiline {
            let r = selectedLinesRange()
            let out = TextOps.indent(ns.substring(with: r), indentStyle)
            replace(r, with: out, selecting: NSRange(location: r.location, length: (out as NSString).length))
        } else {
            insertText(indentStyle.unit, replacementRange: sel)
        }
    }

    override func insertBacktab(_ sender: Any?) {
        let r = selectedLinesRange()
        let out = TextOps.unindent(ns.substring(with: r), width: { if case .spaces(let n) = indentStyle { return n } else { return settings.indentWidth } }())
        let sel = selectedRange()
        let outLen = (out as NSString).length
        replace(r, with: out, selecting: sel.length == 0 ? NSRange(location: min(sel.location, r.location + outLen), length: 0) : NSRange(location: r.location, length: outLen))
    }

    // MARK: clipboard

    private func lineForEmptySelection() -> NSRange? {
        guard settings.cutLine, selectedRange().length == 0, ns.length > 0 else { return nil }
        return ns.lineRange(for: selectedRange())
    }

    private func putOnPasteboard(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    override func copy(_ sender: Any?) {
        if let line = lineForEmptySelection() {
            var text = ns.substring(with: line)
            if !text.hasSuffix("\n") { text += "\n" }
            putOnPasteboard(text)
        } else {
            super.copy(sender)
        }
    }

    override func cut(_ sender: Any?) {
        if let line = lineForEmptySelection() {
            var text = ns.substring(with: line)
            if !text.hasSuffix("\n") { text += "\n" }
            putOnPasteboard(text)
            replace(line, with: "")
        } else {
            super.cut(sender)
        }
    }

    override func paste(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string) else { return super.paste(sender) }
        insertText(LineEndings.normalize(s), replacementRange: selectedRange())
    }

    override func pasteAsPlainText(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string) else { return }
        insertText(LineEndings.normalize(TextOps.trimEnd(TextOps.trimStart(s))), replacementRange: selectedRange())
    }

    // MARK: drawing

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard drawCurrentLine, settings.highlightLine, selectedRange().length == 0,
              let lm = layoutManager, let tc = textContainer else { return }
        let glyph = lm.glyphIndexForCharacter(at: min(selectedRange().location, max(ns.length - 1, 0)))
        var line = ns.length == 0 || selectedRange().location >= ns.length && ns.length > 0 && ns.character(at: ns.length - 1) == 0x0A
            ? lm.extraLineFragmentRect
            : lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        if line.isEmpty { line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil) }
        let origin = textContainerOrigin
        let band = NSRect(x: 0, y: line.minY + origin.y, width: bounds.width, height: line.height)
        guard band.intersects(rect) else { return }
        NSColor.selectedTextBackgroundColor.withAlphaComponent(0.12).setFill()
        band.fill()
        _ = tc
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true
    }
}
