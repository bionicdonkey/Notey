import XCTest
@testable import NoteyCore

final class FileIOTests: XCTestCase {
    var dir: String!

    override func setUp() {
        dir = NSTemporaryDirectory() + "notey-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func p(_ n: String) -> String { (dir as NSString).appendingPathComponent(n) }

    func testSizeTiers() {
        let l = SizeLimits()
        XCTAssertEqual(l.classify(5 << 20), .normal)
        XCTAssertEqual(l.classify((5 << 20) + 1), .large)
        XCTAssertEqual(l.classify((50 << 20) + 1), .veryLarge)
        XCTAssertEqual(l.classify((200 << 20) + 1), .refuse)
    }

    func testBinaryGuardRefusesBinaryButNotWideText() {
        XCTAssertTrue(FileIO.looksBinary(fixture("binary.bin")))
        for t in ["utf16le_bom.txt", "utf16be_bom.txt", "utf32le_bom.txt", "utf16le_nobom.txt"] {
            XCTAssertFalse(FileIO.looksBinary(fixture(t)), t)
        }
    }

    func testOpeningAndSavingEveryFixtureChangesNothing() throws {
        for name in ["utf8_plain.txt", "utf8_bom_crlf.txt", "utf16le_bom.txt", "utf16be_bom.txt", "utf32le_bom.txt",
                     "utf16le_nobom.txt", "cr_only.txt", "no_trailing_newline.txt", "empty.txt", "cp1251.txt",
                     "sjis.txt", "gbk.txt", "latin1_cafe.txt"] {
            let path = p(name)
            try Data(fixture(name)).write(to: URL(fileURLWithPath: path))
            let before = try Data(contentsOf: URL(fileURLWithPath: path))
            let l = try FileIO.read(path)
            try FileIO.save(path, text: l.decoded.text, encoding: l.decoded.encoding, bom: l.decoded.bom, ending: l.decoded.lineEnding)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before, name)
        }
    }

    func testSaveKeepsPermissionsAndLeavesNoTempFile() throws {
        let path = p("script.sh")
        try Data("old".utf8).write(to: URL(fileURLWithPath: path))
        chmod(path, 0o750)
        try FileIO.save(path, text: "new\n", encoding: .utf8, bom: false, ending: .lf)
        var st = stat()
        stat(path, &st)
        XCTAssertEqual(st.st_mode & 0o7777, 0o750)
        XCTAssertEqual(try String(contentsOfFile: path), "new\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir), ["script.sh"])
    }

    func testSaveFollowsASymlinkSoTheLinkSurvives() throws {
        let real = p("real.txt"), link = p("link.txt")
        try Data("a".utf8).write(to: URL(fileURLWithPath: real))
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        try FileIO.save(link, text: "b", encoding: .utf8, bom: false, ending: .lf)
        XCTAssertEqual(try String(contentsOfFile: real), "b")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), real)
    }

    func testFailedSaveLeavesTheOriginalAlone() throws {
        let path = p("keep.txt")
        try Data("original".utf8).write(to: URL(fileURLWithPath: path))
        chmod(dir, 0o500)
        defer { chmod(dir, 0o700) }
        // The directory refuses a temp file, but the file itself is writable: rewritten in place.
        try FileIO.save(path, text: "changed", encoding: .utf8, bom: false, ending: .lf)
        XCTAssertEqual(try String(contentsOfFile: path), "changed")
        chmod(path, 0o400)
        XCTAssertThrowsError(try FileIO.save(path, text: "nope", encoding: .utf8, bom: false, ending: .lf))
        chmod(path, 0o600)
        XCTAssertEqual(try String(contentsOfFile: path), "changed")
    }

    func testReadReportsReadOnlyAndDiskState() throws {
        let path = p("ro.txt")
        try Data("hi".utf8).write(to: URL(fileURLWithPath: path))
        chmod(path, 0o400)
        let l = try FileIO.read(path)
        XCTAssertTrue(l.readOnly)
        XCTAssertEqual(l.disk.size, 2)
        XCTAssertEqual(l.disk.sha256, SessionTools.sha256Hex(Array("hi".utf8)))
    }
}

final class SessionStoreTests: XCTestCase {
    var dir: String!
    override func setUp() { dir = NSTemporaryDirectory() + "notey-session-\(UUID().uuidString)" }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func sample(_ title: String = "Untitled") -> (Session, TabRecord) {
        var s = Session()
        var t = TabRecord(untitled: title)
        t.bufferFile = TabRecord.bufferFileName(for: t.id)
        s.tabs = [t]
        s.activeTab = t.id
        return (s, t)
    }

    func testFreshWhenNothingIsStored() {
        let store = SessionStore(dir: dir)
        let (_, source) = store.load()
        XCTAssertEqual(source, .fresh)
    }

    func testManifestAndBuffersRoundTrip() throws {
        let store = SessionStore(dir: dir)
        let (s, t) = sample()
        try store.writeBuffer(t.bufferFile!, text: "unsaved ✓")
        try store.saveManifest(s)
        let again = SessionStore(dir: dir).load()
        XCTAssertEqual(again.source, .manifest)
        XCTAssertEqual(again.session, s)
        XCTAssertEqual(try store.readBuffer(t.bufferFile!), "unsaved ✓")
    }

    func testPrivatePermissions() throws {
        let store = SessionStore(dir: dir)
        let (s, t) = sample()
        try store.writeBuffer(t.bufferFile!, text: "x")
        try store.saveManifest(s)
        var st = stat()
        stat(dir, &st)
        XCTAssertEqual(st.st_mode & 0o777, 0o700)
        stat((dir as NSString).appendingPathComponent("session.json"), &st)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
        stat((dir as NSString).appendingPathComponent("buffers/\(t.bufferFile!)"), &st)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
    }

    func testCorruptManifestFallsBackToTheBackup() throws {
        let store = SessionStore(dir: dir)
        var (s, _) = sample("first")
        try store.saveManifest(s)
        s.tabs[0].title = "second"
        try store.saveManifest(s)  // the first is now session.json.bak
        try Data("{ broken".utf8).write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent("session.json")))
        let loaded = SessionStore(dir: dir).load()
        XCTAssertEqual(loaded.source, .backup)
        XCTAssertEqual(loaded.session.tabs[0].title, "first")
    }

    func testBothCorruptAreMovedAsideAndWeStartEmpty() throws {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for n in ["session.json", "session.json.bak"] {
            try Data("nope".utf8).write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent(n)))
        }
        let loaded = SessionStore(dir: dir).load()
        guard case .quarantined(let aside) = loaded.source else { return XCTFail("\(loaded.source)") }
        XCTAssertTrue(loaded.session.tabs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: (aside as NSString).appendingPathComponent("session.json")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("session.json")))
    }

    func testANewerSessionIsNeverOverwritten() throws {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent("session.json")
        let future = #"{"version":9,"tabs":"from the future"}"#
        try Data(future.utf8).write(to: URL(fileURLWithPath: path))
        let store = SessionStore(dir: dir)
        XCTAssertEqual(store.load().source, .newer(9))
        try store.saveManifest(sample().0)
        try store.writeBuffer("x.txt", text: "y")
        XCTAssertEqual(try String(contentsOfFile: path), future)
    }

    func testOrphansAreRemovedAndReferencedBuffersKept() throws {
        let store = SessionStore(dir: dir)
        let (s, t) = sample()
        try store.writeBuffer(t.bufferFile!, text: "keep")
        try store.writeBuffer("orphan.txt", text: "drop")
        XCTAssertEqual(store.removeOrphans(s), 1)
        XCTAssertEqual(try store.readBuffer(t.bufferFile!), "keep")
        XCTAssertThrowsError(try store.readBuffer("orphan.txt"))
    }

    func testBadBufferNamesAreRefused() {
        let store = SessionStore(dir: dir)
        for bad in ["../x", "a/b", "..", ""] { XCTAssertThrowsError(try store.readBuffer(bad), bad) }
    }

    func testMissingBufferFileDoesNotBlockOthers() throws {
        let store = SessionStore(dir: dir)
        var (s, t1) = sample("one")
        var t2 = TabRecord(untitled: "two")
        t2.bufferFile = TabRecord.bufferFileName(for: t2.id)
        s.tabs.append(t2)
        try store.writeBuffer(t1.bufferFile!, text: "text one")
        let all = store.readAllBuffers(s)
        XCTAssertEqual(all[t1.id], "text one")
        XCTAssertNil(all[t2.id])
        XCTAssertEqual(all.count, 1)
        t1.dirty = true
    }

    func testClearForgetsEverything() throws {
        let store = SessionStore(dir: dir)
        let (s, t) = sample()
        try store.writeBuffer(t.bufferFile!, text: "x")
        try store.saveManifest(s)
        store.clear()
        XCTAssertEqual(SessionStore(dir: dir).load().source, .fresh)
    }
}
