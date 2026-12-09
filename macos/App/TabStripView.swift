import AppKit

struct TabItem: Equatable {
    var id: String
    var title: String
    var path: String?
    var dirty: Bool
    var pinned: Bool
    var readOnly: Bool
}

protocol TabStripDelegate: AnyObject {
    func tabStrip(_ strip: TabStripView, didSelect id: String)
    func tabStrip(_ strip: TabStripView, didRequestClose id: String)
    func tabStrip(_ strip: TabStripView, didMove id: String, to index: Int)
    func tabStripDidRequestNewTab(_ strip: TabStripView)
    func tabStrip(_ strip: TabStripView, menuFor id: String) -> NSMenu?
}

/// The tab bar: scrollable, draggable, with pinned tabs, a dirty bullet and a close button.
/// Custom-drawn so reordering and pinned/compact layouts stay simple.
final class TabStripView: NSView {
    weak var delegate: TabStripDelegate?
    var items: [TabItem] = [] { didSet { if items != oldValue { relayout() } } }
    var activeID: String? { didSet { if activeID != oldValue { relayout(); scrollActiveIntoView() } } }

    private var frames: [String: NSRect] = [:]
    private var contentWidth: CGFloat = 0
    private var scrollX: CGFloat = 0
    private var hoverID: String?
    private var pressedID: String?
    private var pressedOnClose = false
    private var dragStartX: CGFloat?
    private var dragging = false
    private let plusWidth: CGFloat = 32
    private let pinnedWidth: CGFloat = 38

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 32) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("Tabs")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        relayout()
    }

    private func tabWidth() -> CGFloat {
        let normal = items.filter { !$0.pinned }
        let pinned = CGFloat(items.count - normal.count) * pinnedWidth
        guard !normal.isEmpty else { return 0 }
        let room = bounds.width - plusWidth - pinned
        return min(max(room / CGFloat(normal.count), 110), 220)
    }

    private func relayout() {
        frames = [:]
        var x: CGFloat = 0
        let w = tabWidth()
        for item in items {
            let width = item.pinned ? pinnedWidth : w
            frames[item.id] = NSRect(x: x, y: 0, width: width, height: bounds.height)
            x += width
        }
        contentWidth = x
        scrollX = min(max(scrollX, 0), max(contentWidth - (bounds.width - plusWidth), 0))
        updateToolTips()
        needsDisplay = true
    }

    private func updateToolTips() {
        removeAllToolTips()
        for item in items {
            if let f = frames[item.id] { addToolTip(shifted(f), owner: self, userData: nil) }
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let item = items.first(where: { shifted(frames[$0.id] ?? .zero).contains(point) }) else { return "" }
        return item.path ?? item.title
    }

    private func shifted(_ r: NSRect) -> NSRect { r.offsetBy(dx: -scrollX, dy: 0) }

    private func scrollActiveIntoView() {
        guard let id = activeID, let f = frames[id] else { return }
        let visible = bounds.width - plusWidth
        if f.minX < scrollX { scrollX = f.minX } else if f.maxX > scrollX + visible { scrollX = f.maxX - visible }
        updateToolTips()
        needsDisplay = true
    }

    private func closeRect(_ f: NSRect) -> NSRect { NSRect(x: f.maxX - 24, y: f.midY - 8, width: 16, height: 16) }

    private func itemAt(_ p: NSPoint) -> TabItem? {
        guard p.x < bounds.width - plusWidth else { return nil }
        return items.first { shifted(frames[$0.id] ?? .zero).contains(p) }
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: 0, y: 0, width: bounds.width - plusWidth, height: bounds.height).clip()
        for item in items {
            guard let base = frames[item.id] else { continue }
            let f = shifted(base)
            guard f.intersects(dirtyRect) else { continue }
            let active = item.id == activeID
            let hovered = item.id == hoverID
            if active {
                NSColor.textBackgroundColor.setFill()
                f.fill()
            } else if hovered {
                NSColor.labelColor.withAlphaComponent(0.06).setFill()
                f.fill()
            }
            NSColor.separatorColor.setFill()
            NSRect(x: f.maxX - 1, y: 6, width: 1, height: f.height - 12).fill()
            drawContent(item, in: f, active: active, hovered: hovered)
        }
        NSGraphicsContext.restoreGraphicsState()
        // The new-tab button.
        let plus = NSRect(x: bounds.width - plusWidth, y: 0, width: plusWidth, height: bounds.height)
        NSColor.windowBackgroundColor.setFill()
        plus.fill()
        if let img = NSImage(systemSymbolName: "plus", accessibilityDescription: "New tab") {
            img.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))?.tinted(.secondaryLabelColor).draw(in: NSRect(x: plus.midX - 7, y: plus.midY - 7, width: 14, height: 14))
        }
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    private func drawContent(_ item: TabItem, in f: NSRect, active: Bool, hovered: Bool) {
        let color: NSColor = active ? .labelColor : .secondaryLabelColor
        if item.pinned {
            if let img = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")?.withSymbolConfiguration(.init(pointSize: 11, weight: .regular)) {
                img.tinted(color).draw(in: NSRect(x: f.midX - 6, y: f.midY - 6, width: 12, height: 12))
            }
            if item.dirty {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: f.maxX - 11, y: f.minY + 6, width: 6, height: 6)).fill()
            }
            return
        }
        var title = item.dirty ? "• " + item.title : item.title
        if item.readOnly { title += " 🔒" }
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingMiddle
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: active ? .medium : .regular),
            .foregroundColor: item.dirty && !active ? NSColor.labelColor : color,
            .paragraphStyle: para,
        ]
        let textRect = NSRect(x: f.minX + 12, y: f.midY - 8, width: f.width - 40, height: 16)
        (title as NSString).draw(in: textRect, withAttributes: attrs)
        if active || hovered {
            let c = closeRect(f)
            if let img = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close tab")?.withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) {
                img.tinted(.secondaryLabelColor).draw(in: NSRect(x: c.midX - 4.5, y: c.midY - 4.5, width: 9, height: 9))
            }
        }
    }

    // MARK: mouse

    override func mouseMoved(with event: NSEvent) {
        let id = itemAt(convert(event.locationInWindow, from: nil))?.id
        if id != hoverID {
            hoverID = id
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoverID = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if p.x >= bounds.width - plusWidth {
            delegate?.tabStripDidRequestNewTab(self)
            return
        }
        guard let item = itemAt(p) else {
            if event.clickCount == 2 { delegate?.tabStripDidRequestNewTab(self) }
            return
        }
        pressedID = item.id
        pressedOnClose = !item.pinned && (item.id == activeID || item.id == hoverID) && closeRect(shifted(frames[item.id]!)).insetBy(dx: -3, dy: -3).contains(p)
        dragStartX = p.x
        dragging = false
        if !pressedOnClose { delegate?.tabStrip(self, didSelect: item.id) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let id = pressedID, !pressedOnClose, let start = dragStartX else { return }
        let p = convert(event.locationInWindow, from: nil)
        if !dragging && abs(p.x - start) < 5 { return }
        dragging = true
        // The tab under the pointer decides the slot: move past its middle to swap.
        guard let current = items.firstIndex(where: { $0.id == id }) else { return }
        let x = p.x + scrollX
        var target = items.count - 1
        for (i, item) in items.enumerated() {
            if let f = frames[item.id], x < f.midX {
                target = i
                break
            }
        }
        if target != current { delegate?.tabStrip(self, didMove: id, to: target) }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if pressedOnClose, let id = pressedID, let f = frames[id], closeRect(shifted(f)).insetBy(dx: -3, dy: -3).contains(p) {
            delegate?.tabStrip(self, didRequestClose: id)
        }
        pressedID = nil
        pressedOnClose = false
        dragging = false
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, let item = itemAt(convert(event.locationInWindow, from: nil)) {
            delegate?.tabStrip(self, didRequestClose: item.id)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let item = itemAt(convert(event.locationInWindow, from: nil)) else { return nil }
        return delegate?.tabStrip(self, menuFor: item.id)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollX = min(max(scrollX - delta, 0), max(contentWidth - (bounds.width - plusWidth), 0))
        updateToolTips()
        needsDisplay = true
    }
}

extension NSImage {
    /// A template symbol drawn in one colour.
    func tinted(_ color: NSColor) -> NSImage {
        let img = copy() as! NSImage
        img.lockFocus()
        color.set()
        NSRect(origin: .zero, size: img.size).fill(using: .sourceAtop)
        img.unlockFocus()
        img.isTemplate = false
        return img
    }
}
