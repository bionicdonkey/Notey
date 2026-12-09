import AppKit

enum StatusItem { case language, indentation, encoding, lineEnding, zoom }

protocol StatusBarDelegate: AnyObject {
    func statusBar(_ bar: StatusBarView, menuFor item: StatusItem) -> NSMenu?
    func statusBarDidClickZoom(_ bar: StatusBarView)
}

/// `Ln 41, Col 7 · language · indentation · encoding · line ending · zoom`, each a button that
/// opens its picker (spec §6.7).
final class StatusBarView: NSView {
    weak var delegate: StatusBarDelegate?
    private let position = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private var buttons: [StatusItem: NSButton] = [:]

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 24) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        position.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        position.textColor = .secondaryLabelColor
        position.setAccessibilityLabel("Cursor position")
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .systemOrange
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 6)
        stack.addArrangedSubview(position)
        stack.addArrangedSubview(note)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        stack.addArrangedSubview(spacer)
        for (item, label) in [(StatusItem.language, "Language"), (.indentation, "Indentation"), (.encoding, "Encoding"), (.lineEnding, "Line ending"), (.zoom, "Zoom")] {
            let b = NSButton(title: "", target: self, action: #selector(clicked(_:)))
            b.bezelStyle = .accessoryBarAction
            b.isBordered = false
            b.font = NSFont.systemFont(ofSize: 11)
            b.contentTintColor = .secondaryLabelColor
            b.tag = [StatusItem.language, .indentation, .encoding, .lineEnding, .zoom].firstIndex(of: item)!
            b.setAccessibilityLabel(label)
            buttons[item] = b
            stack.addArrangedSubview(b)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    func update(position text: String, language: String, indentation: String, encoding: String, encodingIsGuess: Bool,
                lineEnding: String, zoom: String, note: String?) {
        position.stringValue = text
        buttons[.language]?.title = language
        buttons[.indentation]?.title = indentation
        buttons[.encoding]?.title = encoding
        buttons[.encoding]?.contentTintColor = encodingIsGuess ? .systemOrange : .secondaryLabelColor
        buttons[.lineEnding]?.title = lineEnding
        buttons[.zoom]?.title = zoom
        self.note.stringValue = note ?? ""
    }

    @objc private func clicked(_ sender: NSButton) {
        let all: [StatusItem] = [.language, .indentation, .encoding, .lineEnding, .zoom]
        let item = all[sender.tag]
        if item == .zoom { return delegate?.statusBarDidClickZoom(self) ?? () }
        guard let menu = delegate?.statusBar(self, menuFor: item) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }
}
