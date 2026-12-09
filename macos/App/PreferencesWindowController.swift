import AppKit
import NoteyCore
import SwiftUI

/// Preferences: SwiftUI views over the same UserDefaults keys `Settings` reads.
final class PreferencesWindowController: NSWindowController {
    convenience init() {
        let host = NSHostingController(rootView: PreferencesView())
        let w = NSWindow(contentViewController: host)
        w.title = "Preferences"
        w.styleMask = [.titled, .closable]
        w.setContentSize(NSSize(width: 520, height: 400))
        w.isRestorable = false
        w.center()
        self.init(window: w)
    }
}

struct PreferencesView: View {
    @AppStorage(Settings.Key.fontSize) private var fontSize = 13.0
    @AppStorage(Settings.Key.indentWidth) private var indentWidth = 4
    @AppStorage(Settings.Key.insertSpaces) private var insertSpaces = true
    @AppStorage(Settings.Key.autoIndent) private var autoIndent = true
    @AppStorage(Settings.Key.wordWrap) private var wordWrap = false
    @AppStorage(Settings.Key.lineNumbers) private var lineNumbers = true
    @AppStorage(Settings.Key.highlightLine) private var highlightLine = true
    @AppStorage(Settings.Key.cutLine) private var cutLine = true
    @AppStorage(Settings.Key.ensureFinalNewline) private var ensureFinalNewline = false
    @AppStorage(Settings.Key.appearance) private var appearance = "system"
    @AppStorage(Settings.Key.defaultEncoding) private var defaultEncoding = "UTF-8"
    @AppStorage(Settings.Key.defaultLineEnding) private var defaultLineEnding = "lf"
    @AppStorage(Settings.Key.defaultBOM) private var defaultBOM = false
    @AppStorage(Settings.Key.rememberSession) private var rememberSession = true
    @AppStorage(Settings.Key.dateFormat) private var dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    @AppStorage("rememberSearchHistory") private var rememberSearchHistory = true
    @State private var cleared = false

    var body: some View {
        TabView {
            Form {
                Stepper("Font size: \(Int(fontSize))", value: $fontSize, in: 8...36)
                Stepper("Indent width: \(indentWidth)", value: $indentWidth, in: 1...16)
                Toggle("Insert spaces instead of tabs", isOn: $insertSpaces)
                Toggle("Auto-indent new lines", isOn: $autoIndent)
                Toggle("Word wrap", isOn: $wordWrap)
                Toggle("Line numbers", isOn: $lineNumbers)
                Toggle("Highlight the current line", isOn: $highlightLine)
                Toggle("Cut or copy the line when nothing is selected", isOn: $cutLine)
                Toggle("Ensure a newline at the end of files", isOn: $ensureFinalNewline)
                TextField("Date format (F5)", text: $dateFormat)
            }
            .tabItem { Label("Editor", systemImage: "text.cursor") }
            .padding(20)
            // Fill the tab and sit at the top; a short page would otherwise float in the middle.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Form {
                Picker("Theme", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
            }
            .tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
            .padding(20)
            // Fill the tab and sit at the top; a short page would otherwise float in the middle.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Form {
                Picker("Default encoding", selection: $defaultEncoding) {
                    ForEach(TextEncoding.all, id: \.name) { Text($0.label).tag($0.name) }
                }
                Toggle("Write a byte order mark in new UTF-8 files", isOn: $defaultBOM)
                Picker("Default line ending", selection: $defaultLineEnding) {
                    Text("LF (Unix)").tag("lf")
                    Text("CRLF (Windows)").tag("crlf")
                    Text("CR (classic Mac)").tag("cr")
                }
            }
            .tabItem { Label("Files", systemImage: "doc") }
            .padding(20)
            // Fill the tab and sit at the top; a short page would otherwise float in the middle.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Form {
                Toggle("Remember tabs between sessions", isOn: $rememberSession)
                Toggle("Remember search history", isOn: $rememberSearchHistory)
                Button("Clear Saved Session") {
                    SessionStore(dir: SessionStore.defaultDir()).clear()
                    cleared = true
                }
                if cleared { Text("The saved session was cleared. Open tabs are kept until you quit.").font(.caption).foregroundStyle(.secondary) }
            }
            .tabItem { Label("Session", systemImage: "clock.arrow.circlepath") }
            .padding(20)
            // Fill the tab and sit at the top; a short page would otherwise float in the middle.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 520, height: 400)
    }
}
