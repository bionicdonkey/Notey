import AppKit
import NoteyCore

enum FindScope: Int { case tab, selection, allTabs }

/// One line of the all-tabs results list.
struct FindRow {
    var docID: String
    var tab: String
    var hit: SearchHit
}

protocol FindBarDelegate: AnyObject {
    func findQueryChanged()
    func findStep(forward: Bool)
    func findReplaceCurrent()
    func findReplaceAll()
    func findClose()
    func findScopeChanged()
    func findRowChosen(_ row: FindRow)
}

/// The find and replace bar (spec §8.1–8.3): query and replacement fields with history, the three
/// option toggles, the scope, a match counter, and the all-tabs results list. It only collects
/// input and shows results; `FindCoordinator` does the searching.
final class FindBarView: NSView, NSComboBoxDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: FindBarDelegate?

    let findField = NSComboBox()
    let replaceField = NSComboBox()
    private let caseButton = NSButton(title: "Aa", target: nil, action: nil)
    private let wordButton = NSButton(title: "ab", target: nil, action: nil)
    private let regexButton = NSButton(title: ".*", target: nil, action: nil)
    private let scopePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let counter = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let previous = NSButton()
    private let next = NSButton()
    private let closeButton = NSButton()
    private let replaceButton = NSButton(title: "Replace", target: nil, action: nil)
    private let replaceAllButton = NSButton(title: "Replace All", target: nil, action: nil)
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let root = NSStackView()
    private let replaceRow = NSStackView()
    private var tableHeight: NSLayoutConstraint!
    private(set) var rows: [FindRow] = []

    private(set) var isShown = false
    var replaceVisible: Bool { !replaceRow.isHidden }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: state the coordinator reads and writes

    var query: SearchQuery {
        SearchQuery(pattern: findField.stringValue, regex: regexButton.state == .on,
                    caseSensitive: caseButton.state == .on, wholeWord: wordButton.state == .on)
    }

    var replacement: String { replaceField.stringValue }

    var scope: FindScope {
        get { FindScope(rawValue: scopePopUp.indexOfSelectedItem) ?? .tab }
        set { scopePopUp.selectItem(at: newValue.rawValue) }
    }

    func setOptions(caseSensitive: Bool, wholeWord: Bool, regex: Bool) {
        caseButton.state = caseSensitive ? .on : .off
        wordButton.state = wholeWord ? .on : .off
        regexButton.state = regex ? .on : .off
        updateRegexHelp()
    }

    func setHistory(find: [String], replace: [String]) {
        findField.removeAllItems(); findField.addItems(withObjectValues: find)
        replaceField.removeAllItems(); replaceField.addItems(withObjectValues: replace)
    }

    var messageText: String { message.isHidden ? "" : message.stringValue }
    var counterText: String { counter.stringValue }

    func setCounter(_ s: String) { counter.stringValue = s; counter.setAccessibilityLabel(s) }

    func setMessage(_ s: String?, isError: Bool = false) {
        message.stringValue = s ?? ""
        message.textColor = isError ? .systemRed : .secondaryLabelColor
        message.isHidden = (s ?? "").isEmpty
        findField.setAccessibilityHelp(isError ? s : nil)
    }

    func setRows(_ r: [FindRow]) {
        rows = r
        table.reloadData()
        tableScroll.isHidden = r.isEmpty
        tableHeight.constant = r.isEmpty ? 0 : min(CGFloat(r.count) * 18 + 4, 150)
    }

    func present(replace: Bool) {
        isShown = true
        isHidden = false
        zeroHeight?.isActive = false
        replaceRow.isHidden = !replace
        replaceButton.isHidden = !replace
        replaceAllButton.isHidden = !replace
    }

    func dismiss() {
        isShown = false
        zeroHeight?.isActive = true
        isHidden = true
        setRows([])
        setMessage(nil)
    }

    func focusFind(selectAll: Bool = true) {
        window?.makeFirstResponder(findField)
        if selectAll { findField.currentEditor()?.selectAll(nil) }
    }

    // MARK: building

    private func toggle(_ b: NSButton, _ help: String, _ label: String) {
        b.setButtonType(.pushOnPushOff)
        b.bezelStyle = .texturedRounded
        b.controlSize = .small
        b.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        b.toolTip = help
        b.setAccessibilityLabel(label)
        b.target = self
        b.action = #selector(optionChanged(_:))
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
    }

    private func symbolButton(_ b: NSButton, _ symbol: String, _ label: String, _ action: Selector) {
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        b.bezelStyle = .texturedRounded
        b.controlSize = .small
        b.isBordered = true
        b.toolTip = label
        b.setAccessibilityLabel(label)
        b.target = self
        b.action = action
    }

    private func setUp() {
        wantsLayer = true
        for f in [findField, replaceField] {
            f.completes = false
            f.numberOfVisibleItems = 10
            f.controlSize = .small
            f.font = NSFont.systemFont(ofSize: 12)
            f.delegate = self
            f.usesDataSource = false
        }
        findField.placeholderString = "Find"
        findField.setAccessibilityLabel("Find")
        replaceField.placeholderString = "Replace with"
        replaceField.setAccessibilityLabel("Replace with")
        toggle(caseButton, "Match case", "Match case")
        toggle(wordButton, "Whole word", "Whole word")
        toggle(regexButton, "Regular expression", "Regular expression")
        updateRegexHelp()

        scopePopUp.controlSize = .small
        scopePopUp.font = NSFont.systemFont(ofSize: 11)
        scopePopUp.addItems(withTitles: ["This tab", "Selection", "All open tabs"])
        scopePopUp.target = self
        scopePopUp.action = #selector(scopeChanged(_:))
        scopePopUp.setAccessibilityLabel("Search in")

        counter.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        counter.textColor = .secondaryLabelColor
        counter.alignment = .right
        counter.setContentHuggingPriority(.required, for: .horizontal)
        counter.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
        counter.setAccessibilityRole(.staticText)

        symbolButton(previous, "chevron.up", "Previous match", #selector(prevTapped))
        symbolButton(next, "chevron.down", "Next match", #selector(nextTapped))
        symbolButton(closeButton, "xmark", "Close find bar", #selector(closeTapped))

        let flexible = NSView()
        flexible.setContentHuggingPriority(.init(1), for: .horizontal)
        findField.setContentHuggingPriority(.init(10), for: .horizontal)
        findField.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        let top = NSStackView(views: [findField, caseButton, wordButton, regexButton, scopePopUp, counter, previous, next, closeButton])
        top.spacing = 6
        top.alignment = .centerY
        findField.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true

        for b in [replaceButton, replaceAllButton] {
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.target = self
        }
        replaceButton.action = #selector(replaceTapped)
        replaceAllButton.action = #selector(replaceAllTapped)
        replaceField.setContentHuggingPriority(.init(10), for: .horizontal)
        replaceField.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        replaceRow.setViews([replaceField, replaceButton, replaceAllButton], in: .leading)
        replaceRow.spacing = 6
        replaceRow.alignment = .centerY
        replaceRow.isHidden = true

        message.font = NSFont.systemFont(ofSize: 11)
        message.lineBreakMode = .byTruncatingTail
        message.isHidden = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("hit"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 18
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.setAccessibilityLabel("Matches in open tabs")
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .lineBorder
        tableScroll.isHidden = true
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableHeight = tableScroll.heightAnchor.constraint(equalToConstant: 0)
        tableHeight.isActive = true

        root.orientation = .vertical
        root.spacing = 5
        root.alignment = .leading
        root.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        root.translatesAutoresizingMaskIntoConstraints = false
        for v in [top, replaceRow, message, tableScroll] { root.addArrangedSubview(v) }
        addSubview(root)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        let bottom = root.bottomAnchor.constraint(equalTo: separator.topAnchor)
        bottom.priority = .init(750)
        // Rows span the bar: pin their edges so the fields stretch.
        for v in [top, replaceRow, tableScroll] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10).isActive = true
            v.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10).isActive = true
        }
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottom,
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let zero = heightAnchor.constraint(equalToConstant: 0)
        zero.priority = .init(999)
        zero.isActive = true
        zeroHeight = zero
        isHidden = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Find and replace")
    }

    private var zeroHeight: NSLayoutConstraint?

    override func updateLayer() { layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
    override var wantsUpdateLayer: Bool { true }

    private func updateRegexHelp() {
        regexButton.toolTip = "Regular expression (ICU flavour): ^ and $ match at line boundaries, . does not match a newline. Replacement: \\1 or $1 for groups, \\n, \\t."
    }

    // MARK: actions

    @objc private func optionChanged(_ sender: NSButton) { updateRegexHelp(); delegate?.findQueryChanged() }
    @objc private func scopeChanged(_ sender: Any?) { delegate?.findScopeChanged() }
    @objc private func prevTapped() { delegate?.findStep(forward: false) }
    @objc private func nextTapped() { delegate?.findStep(forward: true) }
    @objc private func closeTapped() { delegate?.findClose() }
    @objc private func replaceTapped() { delegate?.findReplaceCurrent() }
    @objc private func replaceAllTapped() { delegate?.findReplaceAll() }
    @objc private func rowClicked() { if table.clickedRow >= 0, table.clickedRow < rows.count { delegate?.findRowChosen(rows[table.clickedRow]) } }

    // MARK: fields

    func controlTextDidChange(_ obj: Notification) {
        if (obj.object as? NSComboBox) === findField { delegate?.findQueryChanged() }
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let box = notification.object as? NSComboBox else { return }
        // The field's text updates after this notification; set it from the chosen item now.
        if box.indexOfSelectedItem >= 0, let item = box.objectValueOfSelectedItem as? String {
            box.stringValue = item
            if box === findField { delegate?.findQueryChanged() }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let backwards = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            if control === replaceField { delegate?.findReplaceCurrent() } else { delegate?.findStep(forward: !backwards) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            delegate?.findClose()
            return true
        default:
            return false
        }
    }

    // MARK: results table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let r = rows[row]
        let font = NSFont.systemFont(ofSize: 11)
        let s = NSMutableAttributedString(string: "\(r.tab):\(r.hit.line + 1)  ", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        let start = s.length
        s.append(NSAttributedString(string: r.hit.preview, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.labelColor]))
        let m = NSRange(location: start + r.hit.previewRange.location, length: r.hit.previewRange.length)
        if NSMaxRange(m) <= s.length {
            s.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35)], range: m)
        }
        return s
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool { false }
}
