import AppKit
import NoteyCore

/// Menu commands that change text or the view. Each acts on the active tab's text view and is one
/// undo step.
extension EditorWindowController {
    var textView: NoteyTextView? { currentPane?.textView }

    // MARK: lines

    enum LineOp: String {
        case duplicate, moveUp, moveDown, delete, join
        case sortAsc, sortDesc, sortAscCI, sortDescCI, sortNumeric
        case dedupe, removeBlank, reverse, trimTrailing, trimLeading
        case upper, lower, title, swap
    }

    @objc func lineOperation(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let op = LineOp(rawValue: raw), let tv = textView else { return }
        run(op, in: tv)
    }

    func run(_ op: LineOp, in tv: NoteyTextView) {
        let ns = tv.ns
        let sel = tv.selectedRange()
        func replaceLines(_ f: (String) -> String, wholeDocumentWhenEmpty: Bool) {
            let r = (wholeDocumentWhenEmpty && sel.length == 0) ? NSRange(location: 0, length: ns.length) : tv.selectedLinesRange()
            let out = f(ns.substring(with: r))
            tv.replace(r, with: out, selecting: NSRange(location: r.location, length: (out as NSString).length))
        }
        func replaceSelectionOrWord(_ f: (String) -> String) {
            var r = sel
            if r.length == 0 { r = tv.selectionRange(forProposedRange: sel, granularity: .selectByWord) }
            guard r.length > 0 else { return }
            let out = f(ns.substring(with: r))
            tv.replace(r, with: out, selecting: NSRange(location: r.location, length: (out as NSString).length))
        }
        switch op {
        case .duplicate:
            let r = tv.selectedLinesRange()
            let text = ns.substring(with: r)
            tv.replace(NSRange(location: NSMaxRange(r), length: 0), with: "\n" + text,
                       selecting: sel.length == 0 ? NSRange(location: sel.location + (text as NSString).length + 1, length: 0) : NSRange(location: NSMaxRange(r) + 1, length: (text as NSString).length))
        case .moveUp, .moveDown:
            let ix = LineIndex(ns)
            let r = tv.selectedLinesRange()
            let first = ix.line(forOffset: r.location), last = ix.line(forOffset: max(NSMaxRange(r) - (r.length > 0 ? 1 : 0), r.location))
            let up = op == .moveUp
            guard up ? first > 0 : last + 1 < ix.lineCount else { return }
            let neighbour = ix.lineRange(up ? first - 1 : last + 1)
            let block = ns.substring(with: r), other = ns.substring(with: neighbour)
            let combined = up ? NSRange(location: neighbour.location, length: NSMaxRange(r) - neighbour.location) : NSRange(location: r.location, length: NSMaxRange(neighbour) - r.location)
            let out = up ? block + "\n" + other : other + "\n" + block
            let delta = up ? -(other as NSString).length - 1 : (other as NSString).length + 1
            tv.replace(combined, with: out, selecting: NSRange(location: sel.location + delta, length: sel.length))
        case .delete:
            let r = ns.lineRange(for: sel)
            // Take the line break of the previous line when the last line has none, so no empty line stays behind.
            if NSMaxRange(r) == ns.length, r.location > 0, ns.length > 0, ns.character(at: ns.length - 1) != 0x0A {
                tv.replace(NSRange(location: r.location - 1, length: r.length + 1), with: "")
            } else {
                tv.replace(r, with: "")
            }
        case .join:
            let ix = LineIndex(ns)
            var r = tv.selectedLinesRange()
            if sel.length == 0 || !ns.substring(with: sel).contains("\n") {
                let line = ix.line(forOffset: r.location)
                guard line + 1 < ix.lineCount else { return }
                r = NSRange(location: r.location, length: NSMaxRange(ix.lineRange(line + 1)) - r.location)
            }
            let out = TextOps.joinLines(ns.substring(with: r))
            tv.replace(r, with: out, selecting: NSRange(location: r.location, length: (out as NSString).length))
        case .sortAsc: replaceLines({ TextOps.sortLines($0) }, wholeDocumentWhenEmpty: true)
        case .sortDesc: replaceLines({ TextOps.sortLines($0, SortOptions(descending: true)) }, wholeDocumentWhenEmpty: true)
        case .sortAscCI: replaceLines({ TextOps.sortLines($0, SortOptions(caseInsensitive: true)) }, wholeDocumentWhenEmpty: true)
        case .sortDescCI: replaceLines({ TextOps.sortLines($0, SortOptions(descending: true, caseInsensitive: true)) }, wholeDocumentWhenEmpty: true)
        case .sortNumeric: replaceLines({ TextOps.sortLines($0, SortOptions(numeric: true)) }, wholeDocumentWhenEmpty: true)
        case .dedupe: replaceLines(TextOps.dedupeLines, wholeDocumentWhenEmpty: true)
        case .removeBlank: replaceLines(TextOps.removeBlankLines, wholeDocumentWhenEmpty: true)
        case .reverse: replaceLines(TextOps.reverseLines, wholeDocumentWhenEmpty: true)
        case .trimTrailing: replaceLines(TextOps.trimTrailing, wholeDocumentWhenEmpty: true)
        case .trimLeading: replaceLines(TextOps.trimLeading, wholeDocumentWhenEmpty: true)
        case .upper: replaceSelectionOrWord(TextOps.toUpper)
        case .lower: replaceSelectionOrWord(TextOps.toLower)
        case .title: replaceSelectionOrWord(TextOps.toTitle)
        case .swap: replaceSelectionOrWord(TextOps.swapCase)
        }
    }

    // MARK: comments, date

    @objc func toggleComment(_ sender: Any?) {
        guard let tv = textView, let d = workspace.active else { return }
        let syntax = Comments.syntax(forLanguage: effectiveLanguage(d))
        let r = tv.selectedLinesRange()
        let old = tv.ns.substring(with: r)
        guard let out = Comments.toggleLineComment(old, syntax) else { return toastMessage("This language has no comment syntax.") }
        let sel = tv.selectedRange()
        let delta = (out as NSString).length - (old as NSString).length
        tv.replace(r, with: out, selecting: sel.length == 0
            ? NSRange(location: min(max(sel.location + (delta > 0 ? min(delta, 3) : -min(-delta, 3)), r.location), r.location + (out as NSString).length), length: 0)
            : NSRange(location: r.location, length: (out as NSString).length))
    }

    @objc func toggleBlockComment(_ sender: Any?) {
        guard let tv = textView, let d = workspace.active else { return }
        let syntax = Comments.syntax(forLanguage: effectiveLanguage(d))
        guard syntax.block != nil else { return toastMessage("This language has no block comment.") }
        let sel = tv.selectedRange()
        let r = sel.length > 0 ? sel : tv.ns.lineRange(for: sel)
        var target = r
        if sel.length == 0, target.length > 0, tv.ns.character(at: NSMaxRange(target) - 1) == 0x0A { target.length -= 1 }
        guard let out = Comments.toggleBlockComment(tv.ns.substring(with: target), syntax) else { return }
        tv.replace(target, with: out, selecting: NSRange(location: target.location, length: (out as NSString).length))
    }

    @objc func insertDateTime(_ sender: Any?) {
        guard let tv = textView else { return }
        let f = DateFormatter()
        f.dateFormat = Settings.shared.dateFormat.isEmpty ? "yyyy-MM-dd'T'HH:mm:ss" : Settings.shared.dateFormat
        tv.insertText(f.string(from: Date()), replacementRange: tv.selectedRange())
    }

    // MARK: go to line

    @objc func goToLine(_ sender: Any?) {
        guard let p = currentPane else { return }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "LINE or LINE:COLUMN"
        let a = NSAlert()
        a.messageText = "Go to Line"
        a.accessoryView = field
        a.addButton(withTitle: "Go")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let parts = field.stringValue.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let first = parts.first, let line = first else { return NSSound.beep() }
        let col = parts.count > 1 ? parts[1] : nil
        p.goTo(line: line - 1, column: col.map { max($0 - 1, 0) })
    }

    // MARK: view

    @objc func toggleWordWrap(_ sender: Any?) {
        Settings.shared.wordWrap.toggle()
        for p in panes.values { p.setWordWrap(Settings.shared.wordWrap) }
    }

    @objc func toggleLineNumbers(_ sender: Any?) { Settings.shared.lineNumbers.toggle() }
    @objc func toggleHighlightLine(_ sender: Any?) { Settings.shared.highlightLine.toggle() }

    @objc func zoomIn(_ sender: Any?) { setZoom(Settings.shared.zoom + 0.1) }
    @objc func zoomOut(_ sender: Any?) { setZoom(Settings.shared.zoom - 0.1) }
    @objc func zoomReset(_ sender: Any?) { setZoom(1.0) }

    func setZoom(_ z: Double) {
        Settings.shared.zoom = (z * 10).rounded() / 10
        for p in panes.values { p.applySettings() }
        updateStatus()
    }

    // MARK: tabs

    @objc func nextTab(_ sender: Any?) { workspace.activate(offset: 1); showActive() }
    @objc func previousTab(_ sender: Any?) { workspace.activate(offset: -1); showActive() }

    @objc func selectTab(_ sender: NSMenuItem) {
        workspace.activate(number: sender.tag)
        showActive()
    }

    @objc func togglePinTab(_ sender: Any?) {
        guard let id = workspace.activeID else { return }
        workspace.togglePin(id)
        refreshChrome()
        persister.manifestChanged()
    }

    // MARK: find

    @objc func showFind(_ sender: Any?) { find.show(replace: false) }
    @objc func showReplace(_ sender: Any?) { find.show(replace: true) }
    @objc func findNext(_ sender: Any?) { find.findStep(forward: true) }
    @objc func findPrevious(_ sender: Any?) { find.findStep(forward: false) }
    @objc func useSelectionForFind(_ sender: Any?) { find.useSelectionForFind() }
}
