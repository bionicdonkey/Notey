import AppKit
import NoteyCore

/// One tab's editor: the scroll view, text view and gutter, bound to a `Document`.
final class EditorPane: NSObject, NSTextViewDelegate {
    let doc: Document
    let scrollView = NSScrollView()
    let textView: NoteyTextView
    private var ruler: LineNumberRuler!
    private var loading = false
    private var coloring: SyntaxColoring!

    /// The language to colour the text as; nil or unsupported means plain.
    var language: String? { didSet { coloring.setLanguage(language) } }

    /// Called after every user edit.
    var onEdit: ((EditorPane) -> Void)?
    /// Called when the selection moves.
    var onSelection: ((EditorPane) -> Void)?

    init(doc: Document) {
        self.doc = doc
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        textView = NoteyTextView(frame: .zero, textContainer: container)
        super.init()

        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.setAccessibilityLabel("Editor")

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        ruler = LineNumberRuler(scrollView: scrollView, textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.rulersVisible = Settings.shared.lineNumbers
        coloring = SyntaxColoring(textView: textView, scrollView: scrollView)

        doc.textProvider = { [weak self] in self?.textView.string ?? "" }
        doc.refresh = { [weak self] in self?.captureViewState() }
        load(doc.initialText)
        applySettings()
    }

    /// The live text, `\n`-normalised.
    var text: String { textView.string }

    func load(_ text: String) {
        loading = true
        textView.textStorage?.replaceCharacters(in: NSRange(location: 0, length: textView.textStorage?.length ?? 0), with: text)
        textView.undoManager?.removeAllActions()
        loading = false
        ruler.invalidate()
        restoreViewState()
        coloring.textChanged()
    }

    /// Replaces the text as the user would (undoable), e.g. a reload that keeps history.
    func replaceAll(with text: String) {
        textView.replace(NSRange(location: 0, length: (textView.string as NSString).length), with: text)
    }

    // MARK: settings

    func applySettings() {
        let s = Settings.shared
        textView.drawCurrentLine = !doc.largeFile
        textView.isReadOnlyTab = doc.readOnly
        let font = s.editorFont()
        textView.font = font
        textView.textStorage?.addAttribute(.font, value: font, range: NSRange(location: 0, length: textView.textStorage?.length ?? 0))
        textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        let width = CGFloat(s.indentWidth) * NSString(string: " ").size(withAttributes: [.font: font]).width
        let para = NSMutableParagraphStyle()
        para.defaultTabInterval = width
        para.tabStops = []
        textView.defaultParagraphStyle = para
        textView.textStorage?.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: textView.textStorage?.length ?? 0))
        textView.typingAttributes[.paragraphStyle] = para
        setWordWrap(s.wordWrap)
        scrollView.rulersVisible = s.lineNumbers
        ruler.invalidate()
        textView.needsDisplay = true
    }

    func setWordWrap(_ wrap: Bool) {
        guard let tc = textView.textContainer else { return }
        if wrap {
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            tc.widthTracksTextView = true
            tc.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        } else {
            scrollView.hasHorizontalScroller = true
            textView.isHorizontallyResizable = true
            tc.widthTracksTextView = false
            tc.containerSize = NSSize(width: 1e7, height: 1e7)
        }
        textView.needsLayout = true
    }

    // MARK: cursor and scroll state

    func lineIndex() -> LineIndex { ruler.currentIndex() }

    /// 0-based line and column (in characters) of the selection's head.
    func cursorPosition() -> (line: Int, column: Int) {
        let ix = lineIndex()
        let ns = textView.string as NSString
        let loc = min(textView.selectedRange().location, ns.length)
        let line = ix.line(forOffset: loc)
        let start = ix.lineStart(line)
        let column = ns.substring(with: NSRange(location: start, length: loc - start)).count
        return (line, column)
    }

    func position(of offset: Int) -> CursorPosition {
        let ix = lineIndex()
        let ns = textView.string as NSString
        let loc = min(max(offset, 0), ns.length)
        let line = ix.line(forOffset: loc)
        let start = ix.lineStart(line)
        return CursorPosition(line: line, column: ns.substring(with: NSRange(location: start, length: loc - start)).count)
    }

    func offset(of p: CursorPosition) -> Int {
        let ix = lineIndex()
        let ns = textView.string as NSString
        let r = ix.lineRange(p.line)
        let lineText = ns.substring(with: r)
        let chars = Array(lineText)
        let prefix = String(chars.prefix(max(p.column, 0)))
        return r.location + (prefix as NSString).length
    }

    func captureViewState() {
        let sel = textView.selectedRange()
        doc.record.cursor = position(of: sel.location)
        doc.record.selection = sel.length > 0 ? SelectionRange(start: position(of: sel.location), end: position(of: NSMaxRange(sel))) : nil
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            let top = scrollView.contentView.bounds.origin.y - textView.textContainerOrigin.y
            let g = lm.glyphIndex(for: NSPoint(x: 0, y: max(top, 0)), in: tc)
            doc.record.scrollLine = lineIndex().line(forOffset: lm.characterIndexForGlyph(at: g))
        }
    }

    func restoreViewState() {
        let rec = doc.record
        let ns = textView.string as NSString
        if let sel = rec.selection {
            let a = offset(of: sel.start), b = offset(of: sel.end)
            textView.setSelectedRange(NSRange(location: min(a, b), length: abs(b - a)))
        } else {
            textView.setSelectedRange(NSRange(location: min(offset(of: rec.cursor), ns.length), length: 0))
        }
        // Layout is lazy; scroll once it has a size.
        DispatchQueue.main.async { [weak self] in self?.scrollToLine(rec.scrollLine, centering: false) }
    }

    func scrollToLine(_ line: Int, centering: Bool) {
        let ix = lineIndex()
        let range = NSRange(location: ix.lineStart(line), length: 0)
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        let g = lm.glyphIndexForCharacter(at: min(range.location, max((textView.string as NSString).length - 1, 0)))
        let rect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let origin = textView.textContainerOrigin
        var y = rect.minY + origin.y
        if centering { y -= (scrollView.contentView.bounds.height - rect.height) / 2 }
        _ = tc
        let maxY = max(textView.frame.height - scrollView.contentView.bounds.height, 0)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(max(y, 0), maxY)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func goTo(line: Int, column: Int?) {
        let ix = lineIndex()
        let l = min(max(line, 0), ix.lineCount - 1)
        let loc = column.map { offset(of: CursorPosition(line: l, column: $0)) } ?? ix.lineStart(l)
        textView.setSelectedRange(NSRange(location: loc, length: 0))
        scrollToLine(l, centering: true)
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: delegate

    func textDidChange(_ notification: Notification) {
        guard !loading else { return }
        doc.isDirty = true
        coloring.textChanged()
        onEdit?(self)
        onSelection?(self)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !loading else { return }
        onSelection?(self)
    }
}
