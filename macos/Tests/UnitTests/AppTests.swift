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
