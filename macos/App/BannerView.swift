import AppKit

/// A strip above the text: "File changed on disk — Reload / Keep mine".
final class BannerView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let stack = NSStackView()
    private var handlers: [() -> Void] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        label.lineBreakMode = .byTruncatingTail
        label.font = NSFont.systemFont(ofSize: 12)
        label.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isHidden = true
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.22).cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    func show(_ message: String, actions: [(String, () -> Void)]) {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        label.stringValue = message
        stack.addArrangedSubview(label)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        stack.addArrangedSubview(spacer)
        handlers = actions.map { $0.1 }
        for (i, a) in actions.enumerated() {
            let b = NSButton(title: a.0, target: self, action: #selector(tapped(_:)))
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.tag = i
            stack.addArrangedSubview(b)
        }
        isHidden = false
        setAccessibilityLabel(message)
        needsDisplay = true
    }

    func hide() { isHidden = true }

    @objc private func tapped(_ sender: NSButton) { handlers[sender.tag]() }
}

/// A short message at the bottom of the window that fades on its own.
final class ToastView: NSVisualEffectView {
    private let label = NSTextField(labelWithString: "")
    private var work: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        label.font = NSFont.systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 7), label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        alphaValue = 0
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ message: String) {
        label.stringValue = message
        setAccessibilityLabel(message)
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: message])
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().alphaValue = 1 }
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; self?.animator().alphaValue = 0 }
        }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: w)
    }
}
