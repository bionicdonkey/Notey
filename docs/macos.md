# Notey for macOS

A native port, written in Swift with AppKit (and SwiftUI for Preferences). It shares no code with the
Linux app: the two share the behaviour in [`spec.md`](spec.md) and the fixtures in `spec/`, and
`scripts/check-separation.sh` keeps either side from reaching into the other.

Requires macOS 14 or newer. One universal binary (arm64 and x86_64).

## Layout

| Path | Holds |
| --- | --- |
| `macos/Packages/NoteyCore` | Foundation-only port of `src/core`: encodings, line endings, comments, text operations, search and replace, language guessing, the session model and store, atomic file I/O, and the workspace (tabs, pinning, reopen, titles, snapshot and restore). Tested with `swift test`, no Xcode needed |
| `macos/App` | The AppKit app: window, tab strip, editor, status bar, banners, session persister, Preferences |
| `macos/Tests/UnitTests` | App unit tests (menus, text view behaviour, settings) |
| `macos/tools/gen-xcodeproj.py` | Generates `Notey.xcodeproj` (committed). Source files are never listed in it: each target owns a folder. The version comes from `Cargo.toml` |
| `macos/scripts/` | `xcode-test.sh`, `release.sh`, `snapshot.sh`, `mac-sync.sh` |

## Building and testing

On a Mac:

```bash
cd macos
sh scripts/xcode-test.sh        # package tests, universal build, app unit tests
sh scripts/release.sh           # a universal, ad-hoc signed .dmg in macos/build/release
sh scripts/snapshot.sh out.png file.txt   # the app renders its own window to a PNG
```

From another machine, `macos/scripts/mac-sync.sh 'sh scripts/xcode-test.sh'` copies `macos/` and `spec/`
to a Mac over ssh and runs the command there (set `MAC_HOST=user@host`). After changing
`gen-xcodeproj.py`, run it and commit the generated project; CI checks that it is current.

CI (`.github/workflows/macos.yml`) runs the same on an arm64 and an Intel runner, and on a `v*` tag
builds the `.dmg` and attaches it to the release the Debian workflow creates.

## Releases are not signed

There is no Apple Developer ID behind the `.dmg`, so the app is ad-hoc signed and not notarized, and
Gatekeeper blocks it at first launch. The README and the text file inside the disk image give the
steps (Open Anyway, or `xattr -dr com.apple.quarantine`). Adding a Developer ID later means setting
the signing identity in `release.sh` and notarizing; nothing else changes.

## How it differs from the Linux app

Deliberate differences, because the platform differs:

| Area | Linux | macOS |
| --- | --- | --- |
| Shortcuts | Ctrl | Command. Go to line is ⌘L (⌘G is Find Next), Replace is ⌥⌘F, tabs 1 to 9 are ⌘1 to ⌘9 |
| Regular expressions (find bar) | PCRE2 (GLib) | ICU (`NSRegularExpression`). Common syntax is the same; lookbehind length rules, `\h`, `\R` and Unicode classes differ |
| Legacy encodings | `encoding_rs` (WHATWG tables) | Foundation's converters. Detection of a guessed legacy encoding is a heuristic of our own and is always shown as a guess |
| Invalid regex message | the engine's error text | Foundation's generic "The value “…” is invalid."; ICU's detail is not exposed by `NSRegularExpression` |
| Lossy save | numeric references | each unmappable character becomes `?` |
| Session folder | `~/.local/share/notey/session` | `~/Library/Application Support/Notey/session` |
| Quick-actions bar | a bar under the title bar, edited in Preferences (arrows, drag, separators) | the window's toolbar, edited with View ▸ Customize Toolbar… (drag buttons in and out, add spaces; macOS remembers it). View ▸ Hide Toolbar hides it, View ▸ Restore Default Toolbar resets it. 23 actions rather than 25: Comment and Uncomment are one Toggle Comment button |
| Default app per file type, `.desktop`, `RecentManager` | yes | not applicable: Finder's "Open With" and Get Info do this |
| Syntax highlighting | GtkSourceView (about 300 languages) | the app's own table-driven highlighter in `NoteyCore` (`Highlighter.swift`): the languages in the Language menu, no per-language grammar fidelity. Off above 5 MB; only the area around the viewport is painted |

## What the macOS app does not have yet

Working today: tabs (pin, reorder, middle-click and context menu, same-name disambiguation), open and
save with atomic writes, encodings and line endings (status bar menus), size tiers and the binary
guard, the session (unsaved text survives quit, SIGTERM and a crash; restore reconciles with the file
on disk), external-change banners, recent files, reopen closed tab, line numbers, auto-indent,
indent and unindent, cut and copy of the current line, line operations, case conversion, comment
toggling, syntax highlighting, the find and replace bar (regular expressions, whole word, match case, search in the selection or in all open tabs, match highlighting and counter, history, Replace All as one undo step), the customisable toolbar, go to line, zoom, word wrap, Preferences, command-line `+LINE FILE` and `FILE:LINE`.

Not there yet:

- Minimap, show whitespace, right margin guide, auto-closing brackets, style schemes
- Markdown list continuation
- Detecting that an edit was undone back to the saved text (the tab stays marked as modified)

Find bar limits: above 50 MB matches are not counted (Find Next still works); above 10,000 matches only the ones nearest the caret are highlighted; the all-tabs list shows the first 5,000 matches.

Not verified by automation: keyboard-driven tab drags, VoiceOver on the custom tab strip (it is one
custom-drawn view), and Intel-versus-Apple-silicon behaviour beyond what the unit tests exercise.
