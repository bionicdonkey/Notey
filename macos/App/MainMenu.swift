import AppKit

/// The menu bar. Commands that belong to the window have no target, so they travel the responder
/// chain to the window controller; the standard text actions reach the text view the same way.
enum MainMenu {
    static func build(appDelegate: AppDelegate) -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ build: (NSMenu) -> Void) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            build(m)
            item.submenu = m
            main.addItem(item)
        }

        func add(_ m: NSMenu, _ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                 target: AnyObject? = nil, tag: Int = 0, represented: Any? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = key.isEmpty ? [] : mods
            i.target = target
            i.tag = tag
            i.representedObject = represented
            m.addItem(i)
        }

        submenu("Notey") { m in
            add(m, "About Notey", #selector(AppDelegate.showAbout(_:)), target: appDelegate)
            m.addItem(.separator())
            add(m, "Preferences…", #selector(AppDelegate.showPreferences(_:)), ",", target: appDelegate)
            m.addItem(.separator())
            let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
            let sm = NSMenu(title: "Services")
            services.submenu = sm
            NSApplication.shared.servicesMenu = sm
            m.addItem(services)
            m.addItem(.separator())
            add(m, "Hide Notey", #selector(NSApplication.hide(_:)), "h")
            add(m, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            add(m, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
            m.addItem(.separator())
            add(m, "Quit Notey", #selector(NSApplication.terminate(_:)), "q")
        }

        submenu("File") { m in
            add(m, "New Tab", #selector(EditorWindowController.newTab(_:)), "t")
            add(m, "New", #selector(EditorWindowController.newTab(_:)), "n")
            add(m, "Open…", #selector(EditorWindowController.openDocument(_:)), "o")
            let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
            let rm = NSMenu(title: "Open Recent")
            rm.delegate = appDelegate
            recent.submenu = rm
            m.addItem(recent)
            m.addItem(.separator())
            add(m, "Save", #selector(EditorWindowController.saveDocument(_:)), "s")
            add(m, "Save As…", #selector(EditorWindowController.saveDocumentAs(_:)), "s", [.command, .shift])
            add(m, "Save All", #selector(EditorWindowController.saveAllDocuments(_:)), "s", [.command, .option])
            m.addItem(.separator())
            add(m, "Reload from Disk", #selector(EditorWindowController.reloadFromDisk(_:)), "r")
            m.addItem(.separator())
            add(m, "Close Tab", #selector(EditorWindowController.closeTab(_:)), "w")
            add(m, "Reopen Closed Tab", #selector(EditorWindowController.reopenClosedTab(_:)), "t", [.command, .shift])
        }

        submenu("Edit") { m in
            add(m, "Undo", Selector(("undo:")), "z")
            add(m, "Redo", Selector(("redo:")), "z", [.command, .shift])
            m.addItem(.separator())
            add(m, "Cut", #selector(NSText.cut(_:)), "x")
            add(m, "Copy", #selector(NSText.copy(_:)), "c")
            add(m, "Paste", #selector(NSText.paste(_:)), "v")
            add(m, "Paste as Plain Text", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .shift])
            add(m, "Delete", #selector(NSText.delete(_:)))
            add(m, "Select All", #selector(NSText.selectAll(_:)), "a")
            m.addItem(.separator())

            let lines = NSMenuItem(title: "Lines", action: nil, keyEquivalent: "")
            let lm = NSMenu(title: "Lines")
            let op = #selector(EditorWindowController.lineOperation(_:))
            add(lm, "Duplicate Line", op, "d", [.command, .shift], represented: "duplicate")
            add(lm, "Move Line Up", op, String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)), [.option], represented: "moveUp")
            add(lm, "Move Line Down", op, String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)), [.option], represented: "moveDown")
            add(lm, "Delete Line", op, "k", [.command, .shift], represented: "delete")
            add(lm, "Join Lines", op, "j", [.command], represented: "join")
            lm.addItem(.separator())
            add(lm, "Sort Ascending", op, represented: "sortAsc")
            add(lm, "Sort Descending", op, represented: "sortDesc")
            add(lm, "Sort Ascending (Ignore Case)", op, represented: "sortAscCI")
            add(lm, "Sort Descending (Ignore Case)", op, represented: "sortDescCI")
            add(lm, "Sort Numerically", op, represented: "sortNumeric")
            lm.addItem(.separator())
            add(lm, "Remove Duplicate Lines", op, represented: "dedupe")
            add(lm, "Remove Blank Lines", op, represented: "removeBlank")
            add(lm, "Reverse Lines", op, represented: "reverse")
            add(lm, "Trim Trailing Whitespace", op, represented: "trimTrailing")
            add(lm, "Trim Leading Whitespace", op, represented: "trimLeading")
            lines.submenu = lm
            m.addItem(lines)

            let cases = NSMenuItem(title: "Convert Case", action: nil, keyEquivalent: "")
            let cm = NSMenu(title: "Convert Case")
            add(cm, "UPPERCASE", op, represented: "upper")
            add(cm, "lowercase", op, represented: "lower")
            add(cm, "Title Case", op, represented: "title")
            add(cm, "sWAP cASE", op, represented: "swap")
            cases.submenu = cm
            m.addItem(cases)
            m.addItem(.separator())
            add(m, "Toggle Comment", #selector(EditorWindowController.toggleComment(_:)), "/")
            add(m, "Toggle Block Comment", #selector(EditorWindowController.toggleBlockComment(_:)), "a", [.command, .option])
            add(m, "Insert Date and Time", #selector(EditorWindowController.insertDateTime(_:)), String(Character(UnicodeScalar(NSF5FunctionKey)!)), [])
        }

        submenu("Find") { m in
            add(m, "Find…", #selector(EditorWindowController.showFind(_:)), "f")
            add(m, "Find and Replace…", #selector(EditorWindowController.showReplace(_:)), "f", [.command, .option])
            add(m, "Find Next", #selector(EditorWindowController.findNext(_:)), "g")
            add(m, "Find Previous", #selector(EditorWindowController.findPrevious(_:)), "g", [.command, .shift])
            add(m, "Use Selection for Find", #selector(EditorWindowController.useSelectionForFind(_:)), "e")
            m.addItem(.separator())
            add(m, "Go to Line…", #selector(EditorWindowController.goToLine(_:)), "l")
        }

        submenu("View") { m in
            add(m, "Word Wrap", #selector(EditorWindowController.toggleWordWrap(_:)), "z", [.option])
            add(m, "Line Numbers", #selector(EditorWindowController.toggleLineNumbers(_:)))
            add(m, "Highlight Current Line", #selector(EditorWindowController.toggleHighlightLine(_:)))
            m.addItem(.separator())
            add(m, "Hide Toolbar", #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option])
            add(m, "Customize Toolbar…", #selector(NSWindow.runToolbarCustomizationPalette(_:)))
            add(m, "Restore Default Toolbar", #selector(EditorWindowController.restoreDefaultToolbar(_:)))
            m.addItem(.separator())
            add(m, "Zoom In", #selector(EditorWindowController.zoomIn(_:)), "+")
            add(m, "Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-")
            add(m, "Actual Size", #selector(EditorWindowController.zoomReset(_:)), "0")
        }

        submenu("Tab") { m in
            add(m, "Next Tab", #selector(EditorWindowController.nextTab(_:)), "\t", [.control])
            add(m, "Previous Tab", #selector(EditorWindowController.previousTab(_:)), "\t", [.control, .shift])
            add(m, "Next Tab", #selector(EditorWindowController.nextTab(_:)), "]", [.command, .shift])
            add(m, "Previous Tab", #selector(EditorWindowController.previousTab(_:)), "[", [.command, .shift])
            m.addItem(.separator())
            add(m, "Pin Tab", #selector(EditorWindowController.togglePinTab(_:)))
            m.addItem(.separator())
            for n in 1...9 { add(m, "Select Tab \(n)", #selector(EditorWindowController.selectTab(_:)), String(n), [.command], tag: n) }
        }

        submenu("Window") { m in
            add(m, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            add(m, "Zoom", #selector(NSWindow.performZoom(_:)))
            m.addItem(.separator())
            add(m, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
            NSApplication.shared.windowsMenu = m
        }

        submenu("Help") { m in
            add(m, "Notey on GitHub", #selector(AppDelegate.openHomepage(_:)), target: appDelegate)
            NSApplication.shared.helpMenu = m
        }
        return main
    }
}
