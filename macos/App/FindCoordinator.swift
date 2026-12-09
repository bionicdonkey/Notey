import AppKit
import NoteyCore

/// Runs the searches for the find bar (spec §8): counting and highlighting off the main thread,
/// stepping through matches, Replace and Replace All (one undo step each), and the all-tabs list.
final class FindCoordinator: FindBarDelegate {
    static let countLimit = 50 << 20  // §8.8: no counting above this
    static let paintLimit = 10_000

    unowned let owner: EditorWindowController
    let bar = FindBarView()
    private var findHistory = SearchHistory()
    private var replaceHistory = SearchHistory()
    private var generation = 0
    private var pending: DispatchWorkItem?
    private let queue = DispatchQueue(label: "casa.alera.Notey.find", qos: .userInitiated)

    private var matches: [NSRange] = []
    private weak var paintedPane: EditorPane?
    private var paintedRanges: [NSRange] = []
    /// The selection that "Selection" scope is limited to (§8.7), captured when it was chosen.
    private var selectionScope: NSRange?
    private var lastEmptyMatch: Int?
    private let defaults = UserDefaults.standard

    init(owner: EditorWindowController) {
        self.owner = owner
        bar.delegate = self
        bar.setOptions(caseSensitive: defaults.bool(forKey: "findCase"), wholeWord: defaults.bool(forKey: "findWord"), regex: defaults.bool(forKey: "findRegex"))
        findHistory = SearchHistory(defaults.stringArray(forKey: "findHistory") ?? [])
        replaceHistory = SearchHistory(defaults.stringArray(forKey: "replaceHistory") ?? [])
        bar.setHistory(find: findHistory.items, replace: replaceHistory.items)
    }

    var isOpen: Bool { bar.isShown }
    private var pane: EditorPane? { owner.currentPane }

    // MARK: opening and closing

    func show(replace: Bool) {
        bar.present(replace: replace)
        if let tv = pane?.textView {
            let sel = tv.selectedRange()
            if sel.length > 0, sel.length <= 200 {
                let s = tv.ns.substring(with: sel)
                if !s.contains("\n") { bar.findField.stringValue = s }
            }
        }
        bar.focusFind()
        update(delay: 0)
    }

    func close() {
        guard bar.isShown else { return }
        generation += 1
        pending?.cancel()
        unpaint()
        bar.dismiss()
        selectionScope = nil
        bar.scope = .tab
        if let tv = pane?.textView { owner.window?.makeFirstResponder(tv) }
    }

    func useSelectionForFind() {
        guard let tv = pane?.textView else { return }
        let sel = tv.selectedRange()
        guard sel.length > 0 else { return }
        let s = tv.ns.substring(with: sel)
        bar.findField.stringValue = s
        remember(find: s)
        if bar.isShown { update(delay: 0) }
    }

    // MARK: notifications from the window

    func tabChanged() {
        guard bar.isShown else { return }
        selectionScope = nil
        if bar.scope == .selection { bar.scope = .tab }
        update(delay: 0)
    }

    func textEdited() { if bar.isShown { update(delay: 0.1, keepingMessage: true) } }

    func selectionMoved() { if bar.isShown { refreshCounter() } }

    // MARK: query

    private var query: SearchQuery { bar.query }

    private func saveOptions() {
        let q = query
        defaults.set(q.caseSensitive, forKey: "findCase")
        defaults.set(q.wholeWord, forKey: "findWord")
        defaults.set(q.regex, forKey: "findRegex")
    }

    private func remember(find: String? = nil, replace: String? = nil) {
        guard defaults.object(forKey: "rememberSearchHistory") == nil || defaults.bool(forKey: "rememberSearchHistory") else { return }
        if let find { findHistory.add(find); defaults.set(findHistory.items, forKey: "findHistory") }
        if let replace { replaceHistory.add(replace); defaults.set(replaceHistory.items, forKey: "replaceHistory") }
        bar.setHistory(find: findHistory.items, replace: replaceHistory.items)
    }

    func findQueryChanged() { saveOptions(); update(delay: 0.1) }

    func findScopeChanged() {
        if bar.scope == .selection {
            let sel = pane?.textView.selectedRange() ?? NSRange(location: 0, length: 0)
            if sel.length == 0 {
                bar.scope = .tab
                bar.setMessage("Select some text first to search in a selection.")
                return
            }
            selectionScope = sel
        } else {
            selectionScope = nil
        }
        update(delay: 0)
    }

    /// The range the current tab is searched in.
    private func scopeRange(in tv: NoteyTextView) -> NSRange {
        let all = NSRange(location: 0, length: tv.ns.length)
        if bar.scope == .selection, let s = selectionScope { return NSIntersectionRange(s, all) }
        return all
    }

    // MARK: counting and highlighting

    private func update(delay: TimeInterval, keepingMessage: Bool = false) {
        pending?.cancel()
        generation += 1
        let gen = generation
        let q = query
        if !keepingMessage { bar.setMessage(nil) }
        guard !q.pattern.isEmpty else {
            matches = []; unpaint(); bar.setRows([]); bar.setCounter("")
            return
        }
        if let err = Search.validate(q) {
            matches = []; unpaint(); bar.setRows([]); bar.setCounter("")
            bar.setMessage(err, isError: true)
            return
        }
        let scope = bar.scope
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if scope == .allTabs { self.searchAllTabs(q, gen) } else { self.searchCurrent(q, gen) }
        }
        pending = work
        if delay == 0 { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }
    }

    private func searchCurrent(_ q: SearchQuery, _ gen: Int) {
        guard let tv = pane?.textView else { return }
        bar.setRows([])
        if tv.ns.length > Self.countLimit {
            matches = []; unpaint(); bar.setCounter("")
            bar.setMessage("Too large to count matches; Find Next still works.")
            return
        }
        let text = tv.string
        let range = scopeRange(in: tv)
        queue.async { [weak self] in
            let found = (try? Search.matches(in: text, q, range: range)) ?? []
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.matches = found
                self.paint()
                self.refreshCounter()
            }
        }
    }

    private func searchAllTabs(_ q: SearchQuery, _ gen: Int) {
        let docs = owner.workspace.documents.map { ($0.id, owner.workspace.displayTitle($0), $0.text) }
        unpaint()
        queue.async { [weak self] in
            var rows = [FindRow]()
            var total = 0
            for (id, title, text) in docs where rows.count < 5000 {
                guard let r = try? Search.matches(in: text, q), !r.isEmpty else { continue }
                total += r.count
                rows += Search.hits(in: text, ranges: r, limit: 5000 - rows.count).map { FindRow(docID: id, tab: title, hit: $0) }
            }
            let shown = rows
            let tabs = Set(shown.map(\.docID)).count
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.matches = []
                self.bar.setRows(shown)
                self.bar.setCounter(total == 0 ? "No results" : "\(total) in \(tabs) tab\(tabs == 1 ? "" : "s")")
            }
        }
    }

    private func refreshCounter() {
        guard bar.scope != .allTabs else { return }
        guard !query.pattern.isEmpty, Search.validate(query) == nil else { bar.setCounter(""); return }
        if matches.isEmpty { bar.setCounter(pane.map { $0.textView.ns.length > Self.countLimit } == true ? "" : "No results"); return }
        let sel = pane?.textView.selectedRange() ?? NSRange(location: 0, length: 0)
        if let i = matches.firstIndex(where: { $0 == sel }) { bar.setCounter("\(i + 1) of \(matches.count)") } else { bar.setCounter("\(matches.count) found") }
    }

    private static let highlight = NSColor.systemYellow.withAlphaComponent(0.4)

    private func paint() {
        unpaint()
        guard let p = pane, let lm = p.textView.layoutManager else { return }
        var list = matches
        if list.count > Self.paintLimit {
            let at = p.textView.selectedRange().location
            let i = matches.firstIndex { $0.location >= at } ?? matches.count - 1
            let lo = max(i - Self.paintLimit / 2, 0)
            list = Array(matches[lo..<min(lo + Self.paintLimit, matches.count)])
        }
        for r in list where r.length > 0 { lm.addTemporaryAttribute(.backgroundColor, value: Self.highlight, forCharacterRange: r) }
        paintedPane = p
        paintedRanges = list
    }

    private func unpaint() {
        guard let p = paintedPane, let lm = p.textView.layoutManager else { paintedRanges = []; return }
        let len = p.textView.ns.length
        for r in paintedRanges {
            let c = NSIntersectionRange(r, NSRange(location: 0, length: len))
            if c.length > 0 { lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: c) }
        }
        paintedRanges = []
        paintedPane = nil
    }

    // MARK: stepping

    func findStep(forward: Bool) {
        let q = query
        guard !q.pattern.isEmpty else { return show(replace: bar.replaceVisible) }
        remember(find: q.pattern)
        if let err = Search.validate(q) { bar.setMessage(err, isError: true); return }
        if bar.scope == .allTabs { return stepAcrossTabs(q, forward: forward) }
        guard let p = pane else { return }
        let tv = p.textView
        let sel = tv.selectedRange()
        let from = forward ? NSMaxRange(sel) : sel.location
        let scope: NSRange? = bar.scope == .selection ? selectionScope : nil
        let skip = forward && sel.length == 0 && lastEmptyMatch == sel.location
        do {
            guard let found = try Search.find(in: tv.string, q, from: from, backwards: !forward, scope: scope, skippingEmptyAtStart: skip) else {
                bar.setMessage("No results")
                return
            }
            select(found.match.range, in: p)
            bar.setMessage(found.wrapped ? "Wrapped" : nil)
            lastEmptyMatch = found.match.range.length == 0 ? found.match.range.location : nil
        } catch {
            bar.setMessage(error.localizedDescription, isError: true)
        }
    }

    /// Steps through the current tab; at its end moves to the next tab that has a match.
    private func stepAcrossTabs(_ q: SearchQuery, forward: Bool) {
        guard let p = pane else { return }
        let tv = p.textView
        let sel = tv.selectedRange()
        let from = forward ? NSMaxRange(sel) : sel.location
        if let found = try? Search.find(in: tv.string, q, from: from, backwards: !forward), !found.wrapped {
            return select(found.match.range, in: p)
        }
        let docs = owner.workspace.documents
        guard let at = docs.firstIndex(where: { $0.id == owner.workspace.activeID }) else { return }
        for step in 1...docs.count {
            let d = docs[((forward ? at + step : at - step) % docs.count + docs.count) % docs.count]
            let text = d.text
            let ns = text as NSString
            guard let f = try? Search.find(in: text, q, from: forward ? 0 : ns.length, backwards: !forward) else { continue }
            owner.workspace.activeID = d.id
            owner.showActive()
            if let np = owner.currentPane { select(f.match.range, in: np) }
            bar.setMessage(step == docs.count ? "Wrapped" : nil)
            return
        }
        bar.setMessage("No results")
    }

    private func select(_ r: NSRange, in p: EditorPane) {
        let tv = p.textView
        tv.setSelectedRange(r)
        tv.scrollRangeToVisible(r)
        tv.showFindIndicator(for: r)
        refreshCounter()
    }

    func findRowChosen(_ row: FindRow) {
        owner.workspace.activeID = row.docID
        owner.showActive()
        if let p = owner.currentPane {
            select(row.hit.range, in: p)
            owner.window?.makeFirstResponder(p.textView)
        }
    }

    // MARK: replacing

    func findReplaceCurrent() {
        let q = query
        guard !q.pattern.isEmpty, let p = pane else { return show(replace: true) }
        if let err = Search.validate(q) { return bar.setMessage(err, isError: true) }
        let tv = p.textView
        guard tv.isEditable else { return bar.setMessage("This tab is read-only.") }
        remember(find: q.pattern, replace: bar.replacement)
        let sel = tv.selectedRange()
        if let re = try? Search.compile(q),
           let m = re.firstMatch(in: tv.string, options: [.anchored, .withoutAnchoringBounds, .withTransparentBounds], range: sel),
           m.range == sel {
            let text = Search.expand(bar.replacement, for: m, in: tv.ns, regex: q.regex)
            let after = NSRange(location: sel.location + (text as NSString).length, length: 0)
            let delta = (text as NSString).length - sel.length
            tv.replace(sel, with: text, selecting: after)
            if var s = selectionScope { s.length = max(s.length + delta, 0); selectionScope = s }
        }
        findStep(forward: true)
    }

    func findReplaceAll() {
        let q = query
        guard !q.pattern.isEmpty else { return show(replace: true) }
        if let err = Search.validate(q) { return bar.setMessage(err, isError: true) }
        remember(find: q.pattern, replace: bar.replacement)
        if bar.scope == .allTabs { return replaceAllInTabs(q) }
        guard let p = pane else { return }
        guard p.textView.isEditable else { return bar.setMessage("This tab is read-only.") }
        let n = apply(q, to: p, in: bar.scope == .selection ? selectionScope : nil)
        bar.setMessage(n == 0 ? "No results" : "Replaced \(n)")
        update(delay: 0, keepingMessage: true)
    }

    /// Replaces every match in `p` as one undo step; returns how many. Only the changed span of the
    /// text is touched, so the caret, scroll position and everything else stay put.
    @discardableResult
    private func apply(_ q: SearchQuery, to p: EditorPane, in range: NSRange?) -> Int {
        let tv = p.textView
        let text = tv.string
        guard let result = try? Search.replaceAll(in: text, q, with: bar.replacement, range: range), result.count > 0 else { return 0 }
        let edit = Search.minimalEdit(from: text, to: result.text)
        tv.replace(edit.range, with: edit.replacement)
        if var s = selectionScope, range != nil { s.length = max(s.length + (result.text as NSString).length - (text as NSString).length, 0); selectionScope = s }
        return result.count
    }

    private func replaceAllInTabs(_ q: SearchQuery) {
        var plan = [(Document, Int)]()
        var skipped = 0
        for d in owner.workspace.documents {
            guard let r = try? Search.matches(in: d.text, q), !r.isEmpty else { continue }
            if d.readOnly { skipped += 1; continue }
            plan.append((d, r.count))
        }
        guard !plan.isEmpty else { return bar.setMessage(skipped > 0 ? "Matches are only in read-only tabs." : "No results") }
        let alert = NSAlert()
        let total = plan.reduce(0) { $0 + $1.1 }
        alert.messageText = "Replace \(total) match\(total == 1 ? "" : "es") in \(plan.count) tab\(plan.count == 1 ? "" : "s")?"
        alert.informativeText = plan.map { "\(owner.workspace.displayTitle($0.0)): \($0.1)" }.joined(separator: "\n")
            + (skipped > 0 ? "\n\n\(skipped) read-only tab\(skipped == 1 ? " was" : "s were") left out." : "")
            + "\n\nEach tab is one undo step."
        alert.addButton(withTitle: "Replace All")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var done = 0
        for (d, _) in plan { done += apply(q, to: owner.pane(for: d), in: nil) }
        bar.setMessage("Replaced \(done) in \(plan.count) tab\(plan.count == 1 ? "" : "s")")
        update(delay: 0, keepingMessage: true)
    }

    func findClose() { close() }
}
