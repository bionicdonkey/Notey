import AppKit
import NoteyCore
import XCTest
@testable import Notey

final class MenuTests: XCTestCase {
    /// Two items on one shortcut means one of them never fires.
    func testNoTwoMenuItemsShareAShortcut() {
        let menu = MainMenu.build(appDelegate: AppDelegate())
        var seen: [String: String] = [:]
        func walk(_ m: NSMenu, path: String) {
            for item in m.items {
                if let sub = item.submenu { walk(sub, path: path + "/" + item.title) }
                guard !item.keyEquivalent.isEmpty else { continue }
                let key = "\(item.keyEquivalentModifierMask.rawValue)+\(item.keyEquivalent)"
                // Next/Previous Tab deliberately have two shortcuts each, with the same title.
                if let other = seen[key], other != item.title { XCTFail("\(key): \(other) and \(item.title)") }
                seen[key] = item.title
            }
        }
        walk(menu, path: "")
        XCTAssertGreaterThan(seen.count, 30)
    }

    func testEveryActionMenuItemHasATargetThatCanHandleIt() {
        let delegate = AppDelegate()  // menu item targets are weak: keep it alive
        let menu = MainMenu.build(appDelegate: delegate)
        let controller = EditorWindowController()
        func walk(_ m: NSMenu) {
            for item in m.items {
                if let sub = item.submenu { walk(sub) }
                guard let action = item.action, item.target == nil else { continue }
                // Standard text, window and application actions are answered further down the chain.
                if controller.responds(to: action) || NSTextView.instancesRespond(to: action) || NSApplication.shared.responds(to: action)
                    || NSWindow.instancesRespond(to: action) || NSText.instancesRespond(to: action) { continue }
                XCTFail("nothing answers \(action) for “\(item.title)”")
            }
        }
        walk(menu)
        withExtendedLifetime(delegate) {}
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsAreWhatTheSpecSays() {
        let s = Settings()
        XCTAssertEqual(s.indentWidth, 4)
        XCTAssertTrue(s.insertSpaces)
        XCTAssertTrue(s.lineNumbers)
        XCTAssertTrue(s.cutLine)
        XCTAssertTrue(s.rememberSession)
        XCTAssertEqual(s.defaultEncoding.name, "UTF-8")
        XCTAssertEqual(s.defaultLineEnding.rawValue, "lf")
        XCTAssertFalse(s.ensureFinalNewline)
    }

    func testZoomIsClampedToTheSpecRange() {
        let s = Settings()
        let before = s.zoom
        defer { s.zoom = before }
        s.zoom = 9
        XCTAssertEqual(s.zoom, 4.0)
        s.zoom = 0.1
        XCTAssertEqual(s.zoom, 0.5)
    }
}

final class TextViewTests: XCTestCase {
    func makeView(_ text: String) -> NoteyTextView {
        let doc = Document(record: TabRecord(untitled: "t"))
        doc.initialText = text
        return EditorPane(doc: doc).textView
    }

    func testEnterKeepsTheIndentation() {
        let tv = makeView("    foo")
        tv.setSelectedRange(NSRange(location: 7, length: 0))
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "    foo\n    ")
    }

    func testTabIndentsEverySelectedLineAndShiftTabUndoesIt() {
        let tv = makeView("a\nb\nc")
        tv.indentOverride = .spaces(2)
        tv.setSelectedRange(NSRange(location: 0, length: 3))
        tv.insertTab(nil)
        XCTAssertEqual(tv.string, "  a\n  b\nc")
        tv.insertBacktab(nil)
        XCTAssertEqual(tv.string, "a\nb\nc")
    }

    func testCutWithNothingSelectedTakesTheLine() {
        let tv = makeView("one\ntwo\nthree")
        tv.setSelectedRange(NSRange(location: 5, length: 0))
        tv.cut(nil)
        XCTAssertEqual(tv.string, "one\nthree")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "two\n")
    }

    func testPasteNormalisesLineEndings() {
        let tv = makeView("")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("a\r\nb\rc", forType: .string)
        tv.paste(nil)
        XCTAssertEqual(tv.string, "a\nb\nc")
    }
}


final class FindBarTests: XCTestCase {
    var controller: EditorWindowController!
    var dir: String!

    override func setUp() {
        super.setUp()
        dir = NSTemporaryDirectory() + "notey-find-\(UUID().uuidString)"
        setenv("NOTEY_SESSION_DIR", dir, 1)
        UserDefaults.standard.set(false, forKey: "rememberSearchHistory")
        controller = EditorWindowController()
        controller.start()
        controller.find.bar.setOptions(caseSensitive: false, wholeWord: false, regex: false)
        controller.find.bar.scope = .tab
    }

    override func tearDown() {
        controller.find.close()
        controller = nil
        unsetenv("NOTEY_SESSION_DIR")
        try? FileManager.default.removeItem(atPath: dir)
        UserDefaults.standard.removeObject(forKey: "rememberSearchHistory")
        super.tearDown()
    }

    var tv: NoteyTextView { controller.currentPane!.textView }
    var find: FindCoordinator { controller.find }

    func load(_ text: String) {
        controller.currentPane!.load(text)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
    }

    func query(_ q: String, replace: String = "") {
        find.show(replace: true)
        find.bar.findField.stringValue = q
        find.bar.replaceField.stringValue = replace
    }

    func testFindNextSelectsEachMatchAndWraps() {
        load("one two one two")
        query("two")
        find.findStep(forward: true)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 4, length: 3))
        find.findStep(forward: true)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 12, length: 3))
        XCTAssertEqual(find.bar.messageText, "")
        find.findStep(forward: true)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 4, length: 3))
        XCTAssertEqual(find.bar.messageText, "Wrapped")
        find.findStep(forward: false)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 12, length: 3))
        XCTAssertEqual(find.bar.messageText, "Wrapped")
    }

    func testNoMatchSaysSoAndLeavesTheSelection() {
        load("abc")
        query("zzz")
        find.findStep(forward: true)
        XCTAssertEqual(find.bar.messageText, "No results")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 0))
    }

    func testReplaceAllIsOneUndoStepAndReportsTheCount() {
        load("foo bar foo\nfoo")
        query("foo", replace: "x")
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "x bar x\nx")
        XCTAssertEqual(find.bar.messageText, "Replaced 3")
        tv.undoManager?.undo()
        XCTAssertEqual(tv.string, "foo bar foo\nfoo")
    }

    func testReplaceCurrentReplacesTheSelectedMatchThenAdvances() {
        load("a1 a2 a3")
        query("a\\d", replace: "Z")
        find.bar.setOptions(caseSensitive: false, wholeWord: false, regex: true)
        find.findStep(forward: true)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 2))
        find.findReplaceCurrent()
        XCTAssertEqual(tv.string, "Z a2 a3")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 2, length: 2))
        find.findReplaceCurrent()
        find.findReplaceCurrent()
        XCTAssertEqual(tv.string, "Z Z Z")
    }

    func testReplaceCurrentOnANonMatchOnlyMovesToTheNextMatch() {
        load("cat dog cat")
        query("cat", replace: "bird")
        tv.setSelectedRange(NSRange(location: 4, length: 3))  // "dog"
        find.findReplaceCurrent()
        XCTAssertEqual(tv.string, "cat dog cat")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 8, length: 3))
    }

    func testRegexGroupsAndEscapesInTheReplacement() {
        load("john@x.org, mary@y.org")
        query("(\\w+)@(\\w+)", replace: "$2:\\1\\t")
        find.bar.setOptions(caseSensitive: false, wholeWord: false, regex: true)
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "x:john\t.org, y:mary\t.org")
    }

    func testPlainModeTreatsThePatternAndReplacementLiterally() {
        load("a.b a+b axb")
        query("a.b", replace: "$1\\n")
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "$1\\n a+b axb")
    }

    func testMatchCaseAndWholeWord() {
        load("Cat cat concat")
        query("cat", replace: "X")
        find.bar.setOptions(caseSensitive: true, wholeWord: true, regex: false)
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "Cat X concat")
    }

    func testInvalidRegexShowsTheEngineErrorAndChangesNothing() {
        load("(a)")
        query("(", replace: "x")
        find.bar.setOptions(caseSensitive: false, wholeWord: false, regex: true)
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "(a)")
        XCTAssertFalse(find.bar.messageText.isEmpty)
    }

    func testSelectionScopeLimitsReplaceAll() {
        load("aa aa aa")
        tv.setSelectedRange(NSRange(location: 3, length: 2))
        query("a", replace: "b")
        find.bar.scope = .selection
        find.findScopeChanged()
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "aa bb aa")
    }

    func testSelectionScopeWithNothingSelectedFallsBackToThisTab() {
        load("aa")
        query("a")
        find.bar.scope = .selection
        find.findScopeChanged()
        XCTAssertEqual(find.bar.scope, .tab)
    }

    func testReadOnlyTabsAreNotReplaced() {
        load("foo")
        controller.workspace.active?.readOnly = true
        controller.currentPane?.applySettings()
        tv.isReadOnlyTab = true
        query("foo", replace: "x")
        find.findReplaceAll()
        XCTAssertEqual(tv.string, "foo")
        XCTAssertEqual(find.bar.messageText, "This tab is read-only.")
    }

    func testEscapeInTheEditorClosesTheBarOnlyWhileItIsOpen() {
        load("x")
        XCTAssertEqual(tv.onEscape?(), false)
        query("x")
        XCTAssertTrue(find.isOpen)
        XCTAssertEqual(tv.onEscape?(), true)
        XCTAssertFalse(find.isOpen)
    }

    func testFindFillsFromASingleLineSelection() {
        load("hello world")
        tv.setSelectedRange(NSRange(location: 6, length: 5))
        find.show(replace: false)
        XCTAssertEqual(find.bar.findField.stringValue, "world")
        load("a\nb")
        tv.setSelectedRange(NSRange(location: 0, length: 3))
        find.bar.findField.stringValue = "keep"
        find.show(replace: false)
        XCTAssertEqual(find.bar.findField.stringValue, "keep", "a multi-line selection is not used as the query")
    }

    func testAllTabsStepMovesToTheNextTabWithAMatch() {
        load("none here")
        let first = controller.workspace.active!
        let second = controller.workspace.newUntitled()
        controller.showActive()
        controller.currentPane!.load("one needle")
        controller.workspace.activeID = first.id
        controller.showActive()
        query("needle")
        find.bar.scope = .allTabs
        find.findStep(forward: true)
        XCTAssertEqual(controller.workspace.activeID, second.id)
        XCTAssertEqual(controller.currentPane!.textView.selectedRange(), NSRange(location: 4, length: 6))
    }
}

final class QuickActionTests: XCTestCase {
    func testIdentifiersAreUniqueAndTheDefaultsAreKnown() {
        let ids = QuickActions.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for id in QuickActions.defaultIDs where id != .space && id != .flexibleSpace {
            XCTAssertNotNil(QuickActions.action(for: id), "\(id.rawValue) is a default but not an action")
        }
        XCTAssertEqual(QuickActions.allowedIDs.count, ids.count + 2)
    }

    func testEveryActionHasAPictureALabelAndATip() {
        for a in QuickActions.all {
            XCTAssertNotNil(QuickActions.image(for: a), "\(a.id): no image (symbol \(a.symbol ?? "glyph \(a.glyph)"))")
            XCTAssertFalse(a.label.isEmpty)
            XCTAssertFalse(a.tip.isEmpty)
        }
    }

    func testEveryActionCanBeAnswered() {
        let controller = EditorWindowController()
        for a in QuickActions.all {
            switch a.kind {
            case .controller(let sel): XCTAssertTrue(controller.responds(to: sel), "\(a.id)")
            case .responder(let sel): XCTAssertTrue(NSTextView.instancesRespond(to: sel), "\(a.id)")
            case .line: break
            }
        }
    }

    func testTheToolbarIsCustomisableAndBuildsEveryItem() throws {
        let controller = EditorWindowController()
        let toolbar = try XCTUnwrap(controller.window?.toolbar)
        XCTAssertTrue(toolbar.allowsUserCustomization)
        XCTAssertTrue(toolbar.autosavesConfiguration)
        for a in QuickActions.all {
            let item = try XCTUnwrap(controller.toolbar(toolbar, itemForItemIdentifier: .init(a.id), willBeInsertedIntoToolbar: false), a.id)
            XCTAssertEqual(item.action, #selector(EditorWindowController.quickAction(_:)))
            XCTAssertTrue(item.target === controller)
        }
        XCTAssertNil(controller.toolbar(toolbar, itemForItemIdentifier: .init("nonsense"), willBeInsertedIntoToolbar: false))
    }

    func testLineActionsRunOnTheEditor() throws {
        let dir = NSTemporaryDirectory() + "notey-qa-\(UUID().uuidString)"
        setenv("NOTEY_SESSION_DIR", dir, 1)
        defer { unsetenv("NOTEY_SESSION_DIR"); try? FileManager.default.removeItem(atPath: dir) }
        let controller = EditorWindowController()
        controller.start()
        let pane = try XCTUnwrap(controller.currentPane)
        pane.load("b\na")
        pane.textView.setSelectedRange(NSRange(location: 0, length: 3))
        let toolbar = try XCTUnwrap(controller.window?.toolbar)
        let undo = try XCTUnwrap(pane.textView.undoManager)
        undo.groupsByEvent = false  // no run loop here: close each press's undo group by hand
        func press(_ id: String) {
            let item = controller.toolbar(toolbar, itemForItemIdentifier: .init(id), willBeInsertedIntoToolbar: false)!
            let edits = id != "undo" && id != "redo"  // undoing inside an open group is an error
            if edits { undo.beginUndoGrouping() }
            controller.quickAction(item)
            if edits { undo.endUndoGrouping() }
        }
        press("sort")
        XCTAssertEqual(pane.textView.string, "a\nb")
        press("upper")
        XCTAssertEqual(pane.textView.string, "A\nB")
        press("undo")
        XCTAssertEqual(pane.textView.string, "a\nb")
        press("redo")
        XCTAssertEqual(pane.textView.string, "A\nB")
    }

    func testRestoreDefaultToolbarReplacesWhatIsThere() throws {
        let controller = EditorWindowController()
        let toolbar = try XCTUnwrap(controller.window?.toolbar)
        toolbar.insertItem(withItemIdentifier: .init("reload"), at: 0)
        controller.restoreDefaultToolbar(nil)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), QuickActions.defaultIDs)
    }
}
