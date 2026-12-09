import AppKit
import NoteyCore

/// The line-number gutter. Numbers the logical lines (a wrapped line is numbered once) and only
/// draws what is on screen, so it stays cheap on large files.
final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?
    private(set) var index = LineIndex("")
    private var indexIsStale = true

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(textChanged), name: NSText.didChangeNotification, object: textView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        nc.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    required init(coder: NSCoder) { fatalError("not used") }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func textChanged() {
        indexIsStale = true
        needsDisplay = true
    }

    @objc private func scrolled() { needsDisplay = true }

    func invalidate() {
        indexIsStale = true
        needsDisplay = true
    }

    /// The up-to-date line index, shared with the status bar.
    func currentIndex() -> LineIndex {
        if indexIsStale, let tv = textView {
            index = LineIndex(tv.string as NSString)
            indexIsStale = false
        }
        return index
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, let sv = scrollView else { return }
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let ix = currentIndex()
        let digits = max(String(ix.lineCount).count, 3)
        let wanted = CGFloat(digits) * 8 + 18
        if abs(ruleThickness - wanted) > 0.5 { ruleThickness = wanted }

        let font = NSFont.monospacedDigitSystemFont(ofSize: max(tv.font?.pointSize ?? 12, 9) * 0.85, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        let visible = sv.contentView.bounds
        let origin = tv.textContainerOrigin
        let glyphs = lm.glyphRange(forBoundingRect: NSRect(x: 0, y: visible.minY - origin.y, width: 1, height: visible.height), in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let length = (tv.string as NSString).length

        func draw(_ n: Int, fragment: NSRect) {
            let label = String(n + 1) as NSString
            let size = label.size(withAttributes: attrs)
            let y = convert(NSPoint(x: 0, y: fragment.minY + origin.y), from: tv).y + (fragment.height - size.height) / 2
            label.draw(at: NSPoint(x: bounds.width - size.width - 8, y: y), withAttributes: attrs)
        }

        var line = ix.line(forOffset: chars.location)
        while line < ix.lineCount {
            let start = ix.lineStart(line)
            if start > NSMaxRange(chars) && start != length { break }
            if start >= length {
                if length == 0 || (tv.string as NSString).character(at: length - 1) == 0x0A {
                    draw(line, fragment: lm.extraLineFragmentRect.isEmpty ? NSRect(x: 0, y: 0, width: 1, height: font.pointSize * 1.4) : lm.extraLineFragmentRect)
                }
                break
            }
            let g = lm.glyphIndexForCharacter(at: start)
            draw(line, fragment: lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil))
            line += 1
        }
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
    }
}
