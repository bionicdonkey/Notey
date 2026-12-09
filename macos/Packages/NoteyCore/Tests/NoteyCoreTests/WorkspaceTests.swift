import XCTest
@testable import NoteyCore

final class WorkspaceTests: XCTestCase {
    var dir: String!
    override func setUp() {
        dir = NSTemporaryDirectory() + "notey-ws-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func file(_ name: String, _ text: String = "x", in sub: String? = nil) -> String {
        var d = dir!
        if let sub { d += "/" + sub; try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) }
        let p = d + "/" + name
        try! Data(text.utf8).write(to: URL(fileURLWithPath: p))
        return p
    }

    func open(_ w: Workspace, _ p: String) -> Document { w.add(file: p, loaded: try! FileIO.read(p)).doc }

    func testUntitledNumbersUseTheLowestFree() {
        let w = Workspace()
        let a = w.newUntitled(), b = w.newUntitled(), c = w.newUntitled()
        XCTAssertEqual([a, b, c].map(\.record.title), ["Untitled", "Untitled 2", "Untitled 3"])
        w.close(b.id)
        XCTAssertEqual(w.newUntitled().record.title, "Untitled 2")
    }

    func testOpeningAnOpenFileActivatesItsTab() {
        let w = Workspace()
        w.newUntitled()
        let p = file("a.txt")
        let (d, existing) = w.add(file: p, loaded: try! FileIO.read(p))
        XCTAssertFalse(existing)
        w.newUntitled()
        let (again, existing2) = w.add(file: p, loaded: try! FileIO.read(p))
        XCTAssertTrue(existing2)
        XCTAssertTrue(again === d)
        XCTAssertEqual(w.activeID, d.id)
    }

    func testOpeningReplacesAnUntouchedEmptyUntitledTab() {
        let w = Workspace()
        w.newUntitled()
        _ = open(w, file("a.txt"))
        XCTAssertEqual(w.documents.count, 1)
        // A dirty untitled tab is kept.
        let u = w.newUntitled()
        u.isDirty = true
        u.initialText = "typed"
        _ = open(w, file("b.txt"))
        XCTAssertEqual(w.documents.count, 3)
    }

    func testClosingTheLastTabLeavesAFreshOne() {
        let w = Workspace()
        let a = w.newUntitled()
        w.close(a.id)
        XCTAssertEqual(w.documents.count, 1)
        XCTAssertNotEqual(w.documents[0].id, a.id)
    }

    func testClosingActivatesTheNeighbour() {
        let w = Workspace()
        let a = w.newUntitled(), b = w.newUntitled(), c = w.newUntitled()
        w.activeID = b.id
        w.close(b.id)
        XCTAssertEqual(w.activeID, c.id)
        w.close(c.id)
        XCTAssertEqual(w.activeID, a.id)
    }

    func testReopenBringsBackUnsavedTextAndKeepsTwentyAtMost() {
        let w = Workspace()
        w.newUntitled()
        let u = w.newUntitled()
        u.initialText = "precious"
        u.isDirty = true
        w.close(u.id)
        let back = w.reopenClosed()!
        XCTAssertEqual(back.text, "precious")
        XCTAssertEqual(w.activeID, back.id)
        for i in 0..<25 {
            let d = w.newUntitled()
            d.initialText = "t\(i)"
            w.close(d.id)
        }
        XCTAssertEqual(w.closed.count, maxClosedTabs)
    }

    func testPinnedTabsStayLeftAndSurviveCloseOthers() {
        let w = Workspace()
        let a = w.newUntitled(), b = w.newUntitled(), c = w.newUntitled()
        w.togglePin(c.id)
        XCTAssertEqual(w.documents.map(\.id), [c.id, a.id, b.id])
        w.move(a.id, to: 0)
        XCTAssertEqual(w.documents.first?.id, c.id)  // an unpinned tab cannot jump the pinned ones
        w.closeOthers(keeping: b.id)
        XCTAssertEqual(Set(w.documents.map(\.id)), [b.id, c.id])
        w.togglePin(c.id)
        XCTAssertEqual(w.documents.map(\.id), [b.id, c.id])
    }

    func testCycleWrapsAndNumbersJump() {
        let w = Workspace()
        let a = w.newUntitled(), b = w.newUntitled()
        XCTAssertEqual(w.activeID, b.id)
        w.activate(offset: 1)
        XCTAssertEqual(w.activeID, a.id)
        w.activate(offset: -1)
        XCTAssertEqual(w.activeID, b.id)
        w.activate(number: 1)
        XCTAssertEqual(w.activeID, a.id)
        w.activate(number: 9)
        XCTAssertEqual(w.activeID, a.id)
    }

    func testSameNamedFilesGetADirectorySuffix() {
        let w = Workspace()
        let a = open(w, file("main.rs", in: "src/ui"))
        let b = open(w, file("main.rs", in: "tests/ui"))
        let c = open(w, file("lib.rs", in: "src"))
        XCTAssertEqual(w.displayTitle(a), "main.rs — src/ui")
        XCTAssertEqual(w.displayTitle(b), "main.rs — tests/ui")
        XCTAssertEqual(w.displayTitle(c), "lib.rs")
        let x = open(w, file("main.rs", in: "other/ui"))
        XCTAssertEqual(w.displayTitle(x), "main.rs — other/ui")
    }

    func testRecentFilesFollowOpens() {
        let w = Workspace()
        _ = open(w, file("a.txt"))
        _ = open(w, file("b.txt"))
        XCTAssertEqual(w.recent.items.map { ($0 as NSString).lastPathComponent }, ["b.txt", "a.txt"])
    }

    func testGuessedEncodingAndBadBytesRaiseBanners() throws {
        let w = Workspace()
        let p = dir + "/cp.txt"
        try Data(fixture("cp1251.txt")).write(to: URL(fileURLWithPath: p))
        XCTAssertEqual(open(w, p).banner, .guessedEncoding("windows-1251"))
        let q = dir + "/bad.txt"
        try Data([0x61, 0xE9]).write(to: URL(fileURLWithPath: q))
        let l = try FileIO.read(q)
        XCTAssertTrue(l.decoded.hadErrors || l.decoded.confidence == .guessed)
    }

    // MARK: session

    func roundTrip(_ w: Workspace, store: SessionStore) -> Workspace {
        let snap = w.snapshot()
        for (f, t) in snap.buffers { try! store.writeBuffer(f, text: t) }
        try! store.saveManifest(snap.session)
        let loaded = SessionStore(dir: store.dir).load()
        let w2 = Workspace()
        w2.restore(loaded.session, buffers: store.readAllBuffers(loaded.session))
        return w2
    }

    func testUntitledTextAndDirtyFileTextSurviveARestart() throws {
        let store = SessionStore(dir: dir + "/session")
        let w = Workspace()
        let u = w.newUntitled()
        u.initialText = "scratch ✓"
        let p = file("n.txt", "on disk")
        let f = open(w, p)
        f.initialText = "edited"
        f.isDirty = true
        w.activeID = f.id
        let w2 = roundTrip(w, store: store)
        XCTAssertEqual(w2.documents.count, 2)
        XCTAssertEqual(w2.documents[0].text, "scratch ✓")
        XCTAssertEqual(w2.documents[1].text, "edited")
        XCTAssertTrue(w2.documents[1].isDirty)
        XCTAssertNil(w2.documents[1].banner)
        XCTAssertEqual(w2.activeID, w2.documents[1].id)
    }

    func testCleanFilesAreReReadAndHaveNoBuffer() throws {
        let w = Workspace()
        let p = file("c.txt", "v1")
        let d = open(w, p)
        let snap = w.snapshot()
        XCTAssertTrue(snap.buffers.isEmpty)
        try Data("v2".utf8).write(to: URL(fileURLWithPath: p))
        let w2 = Workspace()
        w2.restore(snap.session, buffers: [:])
        XCTAssertEqual(w2.documents[0].text, "v2")
        XCTAssertEqual(w2.documents[0].id, d.id)
    }

    func testDirtyTabWhoseFileChangedKeepsTheBufferAndAsks() throws {
        let w = Workspace()
        let p = file("d.txt", "base")
        let d = open(w, p)
        d.initialText = "mine"
        d.isDirty = true
        let snap = w.snapshot()
        try Data("theirs, longer".utf8).write(to: URL(fileURLWithPath: p))
        let w2 = Workspace()
        w2.restore(snap.session, buffers: snap.buffers.reduce(into: [:]) { $0[d.id] = $1.value })
        XCTAssertEqual(w2.documents[0].text, "mine")
        XCTAssertEqual(w2.documents[0].banner, .changedOnDisk)
    }

    func testDeletedFilesAreKeptWithABanner() throws {
        let w = Workspace()
        let p = file("e.txt", "bye")
        _ = open(w, p)
        let snap = w.snapshot()
        try FileManager.default.removeItem(atPath: p)
        let w2 = Workspace()
        w2.restore(snap.session, buffers: [:])
        XCTAssertEqual(w2.documents.count, 1)
        XCTAssertEqual(w2.documents[0].banner, .missingOnRestore)
        XCTAssertEqual(w2.documents[0].record.title, "e.txt")
    }

    func testClosedTabsSurviveARestartWithTheirText() throws {
        let store = SessionStore(dir: dir + "/session")
        let w = Workspace()
        w.newUntitled()
        let u = w.newUntitled()
        u.initialText = "gone but not lost"
        w.close(u.id)
        let w2 = roundTrip(w, store: store)
        XCTAssertEqual(w2.reopenClosed()?.text, "gone but not lost")
    }

    func testRestoreNeverReturnsNoTabs() {
        let w = Workspace()
        w.restore(Session(), buffers: [:])
        XCTAssertEqual(w.documents.count, 1)
        XCTAssertNotNil(w.active)
    }
}

final class LightSnapshotTests: XCTestCase {
    func testLightSnapshotNamesBuffersWithoutCopyingText() {
        let w = Workspace()
        let u = w.newUntitled()
        u.initialText = "typed"
        let snap = w.snapshot(includeText: false)
        XCTAssertEqual(snap.session.tabs[0].bufferFile, TabRecord.bufferFileName(for: u.id))
        XCTAssertTrue(snap.buffers.isEmpty)
        XCTAssertEqual(w.snapshot().buffers.count, 1)
    }
}
