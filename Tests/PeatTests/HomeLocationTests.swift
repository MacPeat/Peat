import Darwin
import XCTest
@testable import PeatKit

/// A chosen data location (#24, #68): the resolver's precedence, the preflight on a folder, the
/// pointer file, and the mover that copies and checks before it removes anything.
final class HomeLocationTests: XCTestCase {
    private var tmp: URL!
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appending(path: "hb-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testPrecedenceExplicitThenEnvThenChosenThenDefault() {
        let d = URL(fileURLWithPath: "/d"), e = URL(fileURLWithPath: "/e"), c = URL(fileURLWithPath: "/c"), x = URL(fileURLWithPath: "/x")
        XCTAssertEqual(PeatPaths.resolve(explicit: x, env: e, configured: c, reachable: true, defaultHome: d).home, x)
        XCTAssertEqual(PeatPaths.resolve(explicit: nil, env: e, configured: c, reachable: true, defaultHome: d).home, e)
        XCTAssertEqual(PeatPaths.resolve(explicit: nil, env: nil, configured: c, reachable: true, defaultHome: d).home, c)
        let unplugged = PeatPaths.resolve(explicit: nil, env: nil, configured: c, reachable: false, defaultHome: d)
        XCTAssertEqual(unplugged.home, d, "an unplugged drive falls back to the default")
        XCTAssertEqual(unplugged.unavailable, c, "and says which location is missing")
        XCTAssertEqual(PeatPaths.resolve(explicit: nil, env: nil, configured: nil, reachable: false, defaultHome: d).home, d)
    }

    func testTemporaryHomeIgnoresDisconnectedStorage() {
        let missing = tmp.appending(path: "removed-disk")
        let standard = tmp.appending(path: "default")
        let resolved = PeatPaths.resolve(explicit: nil, env: tmp, configured: missing, reachable: false, defaultHome: standard)
        XCTAssertEqual(resolved.source, .environment)
        XCTAssertEqual(resolved.home, tmp)
        XCTAssertNil(resolved.unavailable)
        XCTAssertEqual(PeatPaths(home: tmp).homeSource, .explicit)
    }

    func testPointerFileRoundTrip() throws {
        let file = tmp.appending(path: "config.json")
        XCTAssertNil(PeatPaths.configuredHome(from: file))
        try PeatPaths.setConfiguredHome(URL(fileURLWithPath: "/Volumes/Games/Peat"), file: file)
        XCTAssertEqual(PeatPaths.configuredHome(from: file)?.path, "/Volumes/Games/Peat")
        try PeatPaths.setConfiguredHome(nil, file: file)
        XCTAssertNil(PeatPaths.configuredHome(from: file))
    }

    func testLocationPreflight() throws {
        let def = tmp.appending(path: "default"), good = tmp.appending(path: "good"), inside = def.appending(path: "inner")
        try FileManager.default.createDirectory(at: good, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        XCTAssertNil(PeatPaths.locationProblem(good, defaultHome: def))
        XCTAssertNotNil(PeatPaths.locationProblem(tmp.appending(path: "missing"), defaultHome: def))
        XCTAssertNotNil(PeatPaths.locationProblem(inside, defaultHome: def), "inside the default home would move the data into itself")
        XCTAssertNotNil(PeatPaths.locationProblem(tmp, defaultHome: tmp.appending(path: "default")), "the default's own parent is refused too")
        XCTAssertNil(PeatPaths.locationWarning(good), "a local folder is not a share warning")
    }

    // Windows drops a trailing period or space from folder names, and Wine with it: a home folder
    // named "a." became Z:\\Users\\a and the first setup failed with kernel32.dll on every try
    // (highball#547). Such a path is refused before anything boots, and as a chosen location.
    func testWindowsPathProblem() throws {
        XCTAssertNil(PeatPaths.windowsPathProblem(URL(fileURLWithPath: "/Users/a/Library/Application Support/Peat")))
        XCTAssertNil(PeatPaths.windowsPathProblem(URL(fileURLWithPath: "/Users/a.b/.hidden/Peat")), "a period inside or in front is fine")
        XCTAssertNotNil(PeatPaths.windowsPathProblem(URL(fileURLWithPath: "/Users/a./Library/Application Support/Peat")))
        XCTAssertNotNil(PeatPaths.windowsPathProblem(URL(fileURLWithPath: "/Volumes/Games /Peat")), "a trailing space is dropped too")
        XCTAssertNotNil(PeatPaths.windowsPathProblem(URL(fileURLWithPath: "/tmp/Hi?ball")))
        let dotted = tmp.appending(path: "x.", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dotted, withIntermediateDirectories: true)
        XCTAssertNotNil(PeatPaths.locationProblem(dotted, defaultHome: tmp.appending(path: "default")))
    }

    func testCreateRefusesAHomeWindowsCannotReach() async throws {
        let paths = PeatPaths(home: tmp.appending(path: "u./Peat", directoryHint: .isDirectory))
        let json = #"{"id":"x64-a-r1","displayName":"e","arch":"x86_64","minMacOS":"14.0","components":{}}"#
        let engine = InstalledEngine(manifest: try JSONDecoder().decode(EngineManifest.self, from: Data(json.utf8)),
                                     root: tmp.appending(path: "engine"))
        do {
            _ = try await BottleStore(paths: paths).create(name: "Games", engine: engine)
            XCTFail("create must refuse before booting anything")
        } catch let PeatError.invalid(why) {
            XCTAssertTrue(why.contains("u."), why)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.bottle("Games").path), "nothing is made")
    }

    // A failed first boot deletes the half-made environment, so its log keeps what Wine had:
    // drive links, the home and how it resolves, missing builtins, free space, and only the
    // names of inherited WINE and DYLD variables (highball#547, #446).
    func testSetupDiagnosticsNameWhatWineHad() throws {
        let bottle = tmp.appending(path: "bottles/Games", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bottle.appending(path: "dosdevices"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: bottle.appending(path: "dosdevices/z:").path, withDestinationPath: "/")
        let json = #"{"id":"x64-a-r1","displayName":"e","arch":"x86_64","minMacOS":"14.0","components":{}}"#
        let engine = InstalledEngine(manifest: try JSONDecoder().decode(EngineManifest.self, from: Data(json.utf8)),
                                     root: tmp.appending(path: "engine"))
        let lines = BottleStore.setupDiagnostics(bottle: bottle, engine: engine, home: tmp, missing: ["kernel32.dll"],
                                                 environment: ["WINEDEBUG": "+all", "DYLD_LIBRARY_PATH": "/secret", "HOME": "/Users/x"])
        let text = lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("c: -> missing, z: -> /"), text)
        XCTAssertTrue(text.contains("builtins missing: kernel32.dll"), text)
        XCTAssertTrue(text.contains("DYLD_LIBRARY_PATH, WINEDEBUG"), text)
        XCTAssertFalse(text.contains("/secret"), "variable values stay out of the log")
        XCTAssertFalse(text.contains("HOME"), "only WINE and DYLD names are listed")
    }

    // The volume check asks the volume instead of trusting a name. The old check read
    // volumeSupportsSymbolicLinks and refused exFAT by name, but macOS reports exFAT as supporting
    // symbolic links and creates them, so it never fired and the promised refusal never happened
    // (measured 2026-09-09: a home moved to exFAT was accepted and the bottle ran).
    // FAT32 caps a file at one byte under 4 GiB and game files pass that routinely, so a drive
    // that reports a small maximum is refused. Runs only where such a volume is mounted.
    func testSmallMaximumFileSizeIsRefused() throws {
        let fat = URL(fileURLWithPath: "/Volumes/FAT32TEST")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fat.path), "no FAT32 volume mounted")
        let problem = PeatPaths.locationProblem(fat, defaultHome: tmp)
        XCTAssertNotNil(problem)
        XCTAssertTrue(problem?.contains("larger than") == true, "says why, not just no: \(problem ?? "nil")")
    }

    // A game install is tens or hundreds of GB that nobody searches for. After a 75 GB install on
    // 2026-09-09, Spotlight's mds_stores sat at 55% with the load average above 300 and the machine
    // was unusable, which made a game launched into it look hung. ensure() marks the home so
    // Spotlight skips it.
    func testEnsureMarksTheHomeAsNeverIndexed() throws {
        let home = tmp.appending(path: "home")
        let paths = PeatPaths(home: home)
        try paths.ensure()
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appending(path: ".metadata_never_index").path),
                      "engines and environments must not be indexed")
        try paths.ensure()  // idempotent: a second run must not fail on the existing marker
    }

    func testVolumeProbePassesOnAWritableFolderAndLeavesNothing() throws {
        let dir = tmp.appending(path: "vol")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertNil(PeatPaths.volumeProblem(dir, uuid: "fixed-uuid"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [],
                       "the probe cleans up after itself, including the c: link and the executable")
    }

    func testVolumeProbeReportsAnUnwritableFolder() throws {
        let dir = tmp.appending(path: "ro")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        XCTAssertNotNil(PeatPaths.volumeProblem(dir), "a folder it cannot write in is refused")
    }

    func testMoveCopiesChecksThenRemovesAndKeepsLinks() throws {
        XCTAssertTrue(HomeMove.sameLocalVolume(tmp, tmp), "this disk is the clonefile path")
        try assertMoveCopiesChecksThenRemovesAndKeepsLinks(clone: true)
    }

    func testMoveStreamsACompleteTreeWhenCloneIsOff() throws {
        try assertMoveCopiesChecksThenRemovesAndKeepsLinks(clone: false)
    }

    private func assertMoveCopiesChecksThenRemovesAndKeepsLinks(clone: Bool) throws {
        let src = tmp.appending(path: clone ? "src-clone" : "src-stream")
        let dst = tmp.appending(path: clone ? "dst-clone" : "dst-stream")
        let fm = FileManager.default
        try fm.createDirectory(at: src.appending(path: "bottles/Games/dosdevices"), withIntermediateDirectories: true)
        try fm.createDirectory(at: src.appending(path: "engines/e/wine"), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 5000).write(to: src.appending(path: "bottles/Games/system.reg"))
        try Data().write(to: src.appending(path: "bottles/Games/empty.dat"))
        try Data("x".utf8).write(to: src.appending(path: "engines/e/wine/w"))
        try Data("{}".utf8).write(to: src.appending(path: "library.json"))
        try Data("{\"home\":\"/x\"}".utf8).write(to: src.appending(path: "config.json"))
        try fm.createSymbolicLink(atPath: src.appending(path: "bottles/Games/dosdevices/c:").path, withDestinationPath: "../drive_c")
        let before = try HomeMove.tally(src.appending(path: "bottles"))
        var seen: [String] = []
        var lastCopied: Int64 = 0
        var lastItems = 0
        try HomeMove.move(from: src, to: dst, clone: clone) { name, copied, items in
            if seen.last != name { seen.append(name) }
            lastCopied = copied
            lastItems = items
        }
        XCTAssertEqual(seen, ["bottles", "engines", "library.json"], "the pointer file is not data")
        XCTAssertGreaterThan(lastCopied, 0, "byte progress has to move or a network copy looks stuck")
        XCTAssertGreaterThan(lastItems, 0, "file count has to move or a tree of tiny files looks stuck")
        XCTAssertTrue(fm.fileExists(atPath: dst.appending(path: "bottles/Games/system.reg").path))
        XCTAssertEqual(try Data(contentsOf: dst.appending(path: "bottles/Games/empty.dat")).count, 0)
        let after = try HomeMove.tally(dst.appending(path: "bottles"))
        XCTAssertEqual(after.files, before.files); XCTAssertEqual(after.bytes, before.bytes)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dst.appending(path: "bottles/Games/dosdevices/c:").path), "../drive_c", "links travel as links")
        XCTAssertFalse(fm.fileExists(atPath: src.appending(path: "bottles").path), "removed at the source only after the check")
        XCTAssertTrue(fm.fileExists(atPath: src.appending(path: "config.json").path), "the pointer stays put")
        XCTAssertTrue(fm.fileExists(atPath: dst.appending(path: ".metadata_never_index").path),
                      "Spotlight stays off at the destination even when the source marker is not copied")
    }

    /// A Wine prefix has `z:` → `/` and user folders → a directory outside the tree. The mover
    /// copies those as links and never walks through them. Spotlight's `.metadata_never_index`
    /// is skipped at every level: that name inside `drive_c` is what `copyItem` died on over SMB.
    func testMoveDoesNotFollowOutboundLinksOrCopySpotlightMarkers() throws {
        let src = tmp.appending(path: "src"), dst = tmp.appending(path: "dst")
        let outside = tmp.appending(path: "outside")
        let fm = FileManager.default
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try "canary".write(to: outside.appending(path: "canary.txt"), atomically: true, encoding: .utf8)

        let bottle = src.appending(path: "bottles/Games")
        try fm.createDirectory(at: bottle.appending(path: "dosdevices"), withIntermediateDirectories: true)
        try fm.createDirectory(at: bottle.appending(path: "drive_c/users/tester"), withIntermediateDirectories: true)
        try Data("reg".utf8).write(to: bottle.appending(path: "system.reg"))
        try fm.createSymbolicLink(atPath: bottle.appending(path: "dosdevices/c:").path, withDestinationPath: "../drive_c")
        try fm.createSymbolicLink(atPath: bottle.appending(path: "dosdevices/z:").path, withDestinationPath: "/")
        try fm.createSymbolicLink(atPath: bottle.appending(path: "drive_c/users/tester/Documents").path,
                                  withDestinationPath: outside.path)
        XCTAssertTrue(fm.createFile(atPath: src.appending(path: ".metadata_never_index").path, contents: nil))
        XCTAssertTrue(fm.createFile(atPath: bottle.appending(path: "drive_c/.metadata_never_index").path, contents: nil))
        let fifo = bottle.appending(path: "drive_c/run.sock")
        guard mkfifo(fifo.path, 0o644) == 0 else { return XCTFail("mkfifo: \(errno)") }

        try HomeMove.move(from: src, to: dst)

        XCTAssertTrue(fm.fileExists(atPath: src.appending(path: ".metadata_never_index").path),
                      "the source marker is not data and is left in place")
        XCTAssertTrue(fm.fileExists(atPath: dst.appending(path: ".metadata_never_index").path))
        XCTAssertFalse(fm.fileExists(atPath: dst.appending(path: "bottles/Games/drive_c/.metadata_never_index").path),
                       "a marker inside drive_c is Spotlight junk, not Windows data")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dst.appending(path: "bottles/Games/dosdevices/z:").path), "/")
        var zst = stat()
        XCTAssertEqual(lstat(dst.appending(path: "bottles/Games/dosdevices/z:").path, &zst), 0)
        XCTAssertEqual(zst.st_mode & S_IFMT, S_IFLNK, "z: must be a link, not a copy of /")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dst.appending(path: "bottles/Games/dosdevices/c:").path), "../drive_c")
        var dstSt = stat()
        XCTAssertEqual(lstat(dst.appending(path: "bottles/Games/drive_c/users/tester/Documents").path, &dstSt), 0)
        XCTAssertEqual(dstSt.st_mode & S_IFMT, S_IFLNK)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dst.appending(path: "bottles/Games/drive_c/users/tester/Documents").path),
                       outside.path)
        XCTAssertEqual(try String(contentsOf: outside.appending(path: "canary.txt"), encoding: .utf8), "canary")
        XCTAssertTrue(fm.fileExists(atPath: "/usr"), "/ must be untouched")
        var fifoSt = stat()
        XCTAssertNotEqual(lstat(dst.appending(path: "bottles/Games/drive_c/run.sock").path, &fifoSt), 0,
                          "runtime sockets and FIFOs are not environment data")
    }

    func testTallySkipsSpotlightMarker() throws {
        let root = tmp.appending(path: "bottle")
        try FileManager.default.createDirectory(at: root.appending(path: "drive_c"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appending(path: "drive_c/f"))
        XCTAssertTrue(FileManager.default.createFile(atPath: root.appending(path: "drive_c/.metadata_never_index").path, contents: nil))
        let t = try HomeMove.tally(root)
        XCTAssertEqual(t.files, 1)
        XCTAssertEqual(t.bytes, 1)
    }

    func testSameLocalVolumeIsTrueOnTheSameFolder() throws {
        XCTAssertTrue(HomeMove.sameLocalVolume(tmp, tmp),
                      "a copy on this disk may clone; a network share must not")
    }

    func testSameLocalVolumeFailsClosedWhenTheDestinationIsMissing() {
        let missing = URL(fileURLWithPath: "/Volumes/PeatMissingVolume", isDirectory: true)
        XCTAssertFalse(HomeMove.sameLocalVolume(tmp, missing),
                       "a path that cannot be probed must not clonefile")
        XCTAssertNil(PeatPaths.locationWarning(missing),
                     "a missing folder is not a share warning")
    }

    func testSameLocalVolumeIsFalseOnANetworkVolume() throws {
        guard let remote = firstNetworkVolume() else {
            throw XCTSkip("no network volume mounted")
        }
        XCTAssertFalse(HomeMove.sameLocalVolume(tmp, remote),
                       "a network share must stream bytes, never clonefile")
        XCTAssertNotNil(PeatPaths.locationWarning(remote),
                        "a share is a warning, not a refusal")
    }

    /// Any non-local mount under /Volumes, so the test does not name a particular share.
    private func firstNetworkVolume() -> URL? {
        let root = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return nil }
        for name in names {
            let url = root.appending(path: name, directoryHint: .isDirectory)
            var st = statfs()
            guard statfs(url.path, &st) == 0 else { continue }
            if UInt32(st.f_flags) & UInt32(MNT_LOCAL) == 0 { return url }
        }
        return nil
    }

    func testHasData() throws {
        let p = PeatPaths(home: tmp)
        XCTAssertFalse(p.hasData)
        try FileManager.default.createDirectory(at: p.bottles.appending(path: "Games"), withIntermediateDirectories: true)
        XCTAssertTrue(p.hasData)
    }
}
