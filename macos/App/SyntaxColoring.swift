import AppKit
import NoteyCore

/// Colours a pane's text with `NoteyCore.Highlighter`. The colours are layout-manager temporary
/// attributes, so they never touch the text storage: no undo entries, no "modified" mark, and
/// nothing reaches the session or a saved file.
///
/// Lexing runs off the main thread on a copy of the text and is thrown away if the text changed
/// meanwhile. Only the part around the viewport is painted, so a large file stays responsive; it is
/// repainted as the view scrolls. Files over 5 MB are not highlighted at all (spec §7.2).
final class SyntaxColoring {
    static let sizeLimit = 5 << 20

    private weak var textView: NSTextView?
    private weak var scrollView: NSScrollView?
    private var language: String?
    private var tokens: [Token] = []
    private var painted = NSRange(location: 0, length: 0)
    private var generation = 0
    private var pending: DispatchWorkItem?
    private let queue = DispatchQueue(label: "casa.alera.Notey.highlight", qos: .userInitiated)
    private var observer: NSObjectProtocol?

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        self.scrollView = scrollView
        scrollView.contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.viewportMoved()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func setLanguage(_ id: String?) {
        guard id != language else { return }
        language = id
        refresh(delay: 0)
    }

    /// The text changed: recolour soon, after a pause in typing.
    func textChanged() { refresh(delay: 0.12) }

    /// The appearance changed; the dynamic colours repaint themselves, so only a refresh is needed for safety.
    func appearanceChanged() { refresh(delay: 0) }

    private func refresh(delay: TimeInterval) {
        pending?.cancel()
        generation += 1
        let gen = generation
        guard let textView else { return }
        guard let id = language, Highlighter.supports(id), (textView.string as NSString).length <= SyntaxColoring.sizeLimit else {
            clear()
            tokens = []
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let textView = self.textView else { return }
            let text = textView.string
            self.queue.async {
                let found = Highlighter.tokens(for: id, in: text)
                DispatchQueue.main.async {
                    guard self.generation == gen else { return }
                    self.tokens = found
                    self.paint(force: true)
                }
            }
        }
        pending = work
        if delay == 0 { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }
    }

    private func clear() {
        guard let lm = textView?.layoutManager else { return }
        let full = NSRange(location: 0, length: (textView?.string as NSString?)?.length ?? 0)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        lm.removeTemporaryAttribute(.font, forCharacterRange: full)
        painted = NSRange(location: 0, length: 0)
    }

    private func viewportMoved() {
        guard !tokens.isEmpty else { return }
        paint(force: false)
    }

    /// The characters to paint: the viewport plus a margin each way.
    private func window() -> NSRange {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, let sv = scrollView else { return NSRange(location: 0, length: 0) }
        let total = (tv.string as NSString).length
        var visible = sv.contentView.bounds
        visible.origin.x -= tv.textContainerOrigin.x
        visible.origin.y -= tv.textContainerOrigin.y
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let margin = 30_000
        let start = max(chars.location - margin, 0)
        let end = min(NSMaxRange(chars) + margin, total)
        return NSRange(location: start, length: max(end - start, 0))
    }

    private func paint(force: Bool) {
        guard let tv = textView, let lm = tv.layoutManager else { return }
        let win = window()
        let total = (tv.string as NSString).length
        // Skip while the painted window still covers the viewport comfortably.
        if !force {
            let inner = NSRange(location: max(win.location + 10_000, 0), length: max(win.length - 20_000, 0))
            let vis = NSIntersectionRange(painted, win)
            if win.location == 0 && painted.location == 0 && NSMaxRange(painted) >= NSMaxRange(win) { return }
            if inner.length > 0, NSLocationInRange(inner.location, painted), NSLocationInRange(max(NSMaxRange(inner) - 1, 0), painted), vis.length > 0 { return }
        }
        let target = NSIntersectionRange(win, NSRange(location: 0, length: total))
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: painted.length > 0 ? NSIntersectionRange(painted, NSRange(location: 0, length: total)) : target)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: target)
        for t in tokens {
            let r = NSIntersectionRange(t.range, target)
            if r.length == 0 { continue }
            lm.addTemporaryAttribute(.foregroundColor, value: SyntaxColoring.color(t.kind), forCharacterRange: r)
        }
        painted = target
    }

    // MARK: colours

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }

    private static let palette: [TokenKind: NSColor] = [
        .keyword: dynamic(light: (0.61, 0.13, 0.62), dark: (0.99, 0.37, 0.64)),
        .type: dynamic(light: (0.11, 0.43, 0.55), dark: (0.36, 0.84, 0.90)),
        .string: dynamic(light: (0.77, 0.10, 0.09), dark: (0.99, 0.42, 0.36)),
        .comment: dynamic(light: (0.36, 0.42, 0.46), dark: (0.50, 0.55, 0.60)),
        .number: dynamic(light: (0.11, 0.00, 0.81), dark: (0.82, 0.75, 0.40)),
        .constant: dynamic(light: (0.60, 0.30, 0.00), dark: (0.99, 0.65, 0.35)),
        .preprocessor: dynamic(light: (0.39, 0.22, 0.12), dark: (0.99, 0.56, 0.25)),
        .tag: dynamic(light: (0.11, 0.35, 0.70), dark: (0.45, 0.65, 1.00)),
        .attribute: dynamic(light: (0.46, 0.30, 0.00), dark: (0.80, 0.70, 0.45)),
        .heading: dynamic(light: (0.11, 0.35, 0.70), dark: (0.45, 0.65, 1.00)),
        .added: dynamic(light: (0.10, 0.50, 0.15), dark: (0.40, 0.85, 0.45)),
        .removed: dynamic(light: (0.80, 0.10, 0.10), dark: (1.00, 0.45, 0.45)),
        .variable: dynamic(light: (0.20, 0.40, 0.45), dark: (0.55, 0.80, 0.85)),
        .key: dynamic(light: (0.11, 0.35, 0.70), dark: (0.45, 0.65, 1.00)),
    ]

    static func color(_ kind: TokenKind) -> NSColor { palette[kind] ?? .labelColor }
}
