import Darwin
import XCTest
@testable import PeatKit

final class CrossOverLibraryImportTests: XCTestCase {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appending(path: "Peat-CrossOver-\(UUID().uuidString)")
    private var bottles: URL { root.appending(path: "CrossOver/Bottles") }
    private var peat: PeatPaths { PeatPaths(home: root.appending(path: "Peat")) }
    private var store: BottleStore { BottleStore(paths: peat) }
    private let save = "drive_c/users/crossover/AppData/Local/game/save.dat"

    override func tearDownWithError() throws {
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
    }

    private func write(_ data: Data, to file: URL) throws {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    private func write(_ text: String, to file: URL) throws { try write(Data(text.utf8), to: file) }

    private func image(_ machine: UInt16) -> Data {
        var data = Data(repeating: 0, count: 256)
        data[0] = 0x4d; data[1] = 0x5a
        data[0x3c] = 0x80; data[0x80] = 0x50; data[0x81] = 0x45
        data[0x84] = UInt8(machine & 255); data[0x85] = UInt8(machine >> 8)
        return data
    }

    @discardableResult
    private func makeBottle(_ name: String = "Games", template: String = "win10_64") throws -> URL {
        let url = bottles.appending(path: name)
        try write("""
        [Bottle]
        "Template" = "\(template)"
        [EnvironmentVariables]
        "WINEPREFIX" = "/wrong"
        "Template" = "ignored"
        """, to: url.appending(path: "cxbottle.conf"))
        try write("ignore", to: url.appending(path: "cxmenu.conf"))
        try write("ignore", to: url.appending(path: "desktopdata/example.app/launch"))
        for file in ["system.reg", "user.reg", "userdef.reg"] {
            try write("WINE REGISTRY Version 2\n;; fixture\n\n#arch=win64\n", to: url.appending(path: file))
        }
        try write(image(0x8664), to: url.appending(path: "drive_c/windows/system32/ntdll.dll"))
        try write(image(0x014c), to: url.appending(path: "drive_c/windows/syswow64/ntdll.dll"))
        try write(image(0x014c), to: url.appending(path: "drive_c/Program Files (x86)/Steam/steam.exe"))
        try write("original", to: url.appending(path: save))
        try fm.createDirectory(at: url.appending(path: "dosdevices"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: url.appending(path: "dosdevices/c:").path, withDestinationPath: "../drive_c")
        try fm.createSymbolicLink(atPath: url.appending(path: "dosdevices/z:").path, withDestinationPath: "/")
        try fm.createSymbolicLink(atPath: url.appending(path: "drive_c/users/crossover/Documents").path,
                                  withDestinationPath: root.appending(path: "Mac/Documents").path)
        try fm.createSymbolicLink(atPath: url.appending(path: "drive_c/alias").path, withDestinationPath: url.appending(path: save).path)
        return url
    }

    private func review(_ folder: URL? = nil, full: Bool = false) throws -> LibraryImport {
        try LibraryImport(source: .crossOver, home: folder ?? bottles, destination: peat, forceFullCopy: full)
    }

    func testReviewUnderstandsBothFolderShapesAndNeverRunsHooks() throws {
        let first = try makeBottle()
        try makeBottle("Arcade", template: "win11_64")
        let all = try review()
        XCTAssertEqual(all.environments.map(\.id), ["Arcade", "Games"])
        XCTAssertEqual(all.environments.map(\.windows), [.win11, .win10])
        XCTAssertEqual(all.environments.first?.launchers, ["Steam"])
        XCTAssertEqual(all.environments.first?.sharedFolders, ["Documents"])
        XCTAssertEqual(try review(bottles.deletingLastPathComponent()).environments.count, 2)
        XCTAssertEqual(try review(first).environments.map(\.id), ["Games"])
        XCTAssertEqual(all.downloads.map(\.id), [try BundledData.shared.defaultEngine.id])
        XCTAssertTrue(all.selecting([]).downloads.isEmpty)
        XCTAssertFalse(all.rendererDownloads.isEmpty)
        XCTAssertEqual(all.rendererDownloads.map(\.id), all.selecting(["Games"]).rendererDownloads.map(\.id))
        XCTAssertTrue(all.selecting([]).rendererDownloads.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: peat.home.path))
        XCTAssertFalse(fm.fileExists(atPath: first.appending(path: "bottle.json").path))
    }

    func testTrustAppliesOnlyToTheReviewedSelection() throws {
        try makeBottle()
        try makeBottle("Second")
        let all = try review(full: true)
        XCTAssertEqual(LibraryImport.Source.allCases.first, .crossOver)
        var selection = LibraryImport.Selection(all)
        XCTAssertFalse(selection.canImport(all))
        selection.trusted = true
        XCTAssertTrue(selection.canImport(all))
        XCTAssertFalse(try selection.canImport(review(full: true)), "Consent is scoped to one review, even with identical names.")
        selection.ids.remove("Second")
        XCTAssertFalse(selection.trusted)
        selection.trusted = true
        XCTAssertFalse(selection.canImport(all))
        XCTAssertTrue(selection.canImport(all.selecting(selection.ids)))
        selection.ids = []
        selection.trusted = true
        XCTAssertFalse(selection.canImport(all.selecting([])))
    }

    func testFirstRecipeUpdatesWindowsWithoutStartingLogonProgramsEvenOnRetry() async throws {
        let original = try makeBottle("Diablo IV")
        try review().apply()
        let copy = try store.get("Diablo IV")
        let catalog = try BundledData.shared
        let recipe = try XCTUnwrap(catalog.recipes["diablo-iv"])
        let engine = InstalledEngine(manifest: catalog.defaultEngine, root: root.appending(path: "engine"))
        // Simulate a missing 32-bit prefix on the first attempt. Both boots
        // precede the game settings and must skip Windows logon programs.
        try write(#"""
        #!/bin/sh
        if [ "$1" = wineboot ]; then
            echo "$*" >> "$WINEPREFIX/boots"
            if [ "$2" = -fu ]; then
                touch "$WINEPREFIX/drive_c/windows/syswow64/kernel32.dll"
            fi
        fi
        exit 0
        """#, to: engine.wineBinary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: engine.wineBinary.path)
        var runner = RecipeRunner(paths: peat, engine: engine, bottle: copy)
        _ = try await runner.apply(recipe, resolve: { catalog.recipes[$0] })
        let boots = try String(contentsOf: copy.url.appending(path: "boots"), encoding: .utf8)
        XCTAssertEqual(boots.components(separatedBy: "\n").filter { !$0.isEmpty }, ["wineboot -u -r", "wineboot -fu -r"])
        XCTAssertFalse(copy.needsImportSetup)
        XCTAssertFalse(fm.fileExists(atPath: original.appending(path: "boots").path))
        let saved = try store.get("Diablo IV").settings
        XCTAssertEqual(saved.recipes, [recipe.id])
        XCTAssertEqual(saved.renderer, copy.settings.renderer)
        XCTAssertEqual(saved.gameRenderers[recipe.id], .d3dmetal)
        XCTAssertEqual(saved.environment(forGame: recipe.id)["HB_FIBER_MIRROR"], "0")
    }

    func testImportedBattleNetGetsLaunchDefaultsWithoutRunningTheInstaller() throws {
        let original = try makeBottle("Diablo IV")
        let program = "Program Files (x86)/Battle.net/Battle.net Launcher.exe"
        try write(image(0x014c), to: original.appending(path: "drive_c/" + program))
        try review().apply()
        var copy = try store.get("Diablo IV")
        let pin = try XCTUnwrap(GameLauncher.battleNet.installedPin(in: copy))
        XCTAssertEqual(pin.environment["WINE_SIMULATE_WRITECOPY"], "1")
        XCTAssertEqual(pin.environment["WINE_LARGE_ADDRESS_AWARE"], "1")
        XCTAssertTrue(copy.settings.pins.isEmpty)
        XCTAssertTrue(copy.settings.environment.isEmpty)
        XCTAssertTrue(copy.settings.recipes.isEmpty)

        copy.settings.environment["WINE_SIMULATE_WRITECOPY"] = "0"
        let fallback = try XCTUnwrap(GameLauncher.battleNet.installedPin(in: copy))
        XCTAssertNil(fallback.environment["WINE_SIMULATE_WRITECOPY"])
        let saved = Pin(name: "Battle.net", path: program, arguments: ["--custom"], environment: ["WINE_LARGE_ADDRESS_AWARE": "0"])
        copy.settings.pins = [saved]
        XCTAssertEqual(GameLauncher.battleNet.installedPin(in: copy), saved)
        XCTAssertEqual(BattleNetLibrary.launchEnvironment(in: copy, extra: saved.environment), saved.environment)
    }

    func testCopyPreservesProfileAndIsIndependentEvenWhenOriginalDisappears() throws {
        let original = try makeBottle()
        try makeBottle("Skipped")
        try fm.createDirectory(at: peat.bottle("Games"), withIntermediateDirectories: true)
        let chosen = try review().selecting(["Games"])
        let item = try XCTUnwrap(chosen.environments.first)
        XCTAssertEqual(item.name, "Games (CrossOver)")
        try chosen.apply()
        let copy = try store.get(item.name)
        XCTAssertEqual(copy.url.path, peat.bottle(item.name).path)
        XCTAssertTrue(copy.needsImportSetup)
        XCTAssertNil(copy.settings.highball)
        XCTAssertEqual(copy.settings.crossOver?.path, original.resolvingSymlinksInPath().path)
        XCTAssertTrue(copy.settings.environment.isEmpty)
        XCTAssertFalse(copy.settings.rendererExplicit)
        XCTAssertEqual(try review().alreadyImported, ["Games"])
        XCTAssertEqual(try store.list().map(\.name), [item.name])
        for file in ["cxbottle.conf", "cxmenu.conf", "desktopdata"] {
            XCTAssertFalse(fm.fileExists(atPath: copy.url.appending(path: file).path))
        }
        XCTAssertFalse(fm.fileExists(atPath: original.appending(path: "bottle.json").path))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copy.url.appending(path: "dosdevices/c:").path), "../drive_c")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copy.url.appending(path: "dosdevices/z:").path), "/")
        try write("Peat", to: copy.url.appending(path: save))
        XCTAssertEqual(try String(contentsOf: original.appending(path: save), encoding: .utf8), "original")
        try fm.moveItem(at: original, to: root.appending(path: "offline"))
        XCTAssertEqual(try String(contentsOf: copy.driveC.appending(path: "alias"), encoding: .utf8), "Peat")
        let local = save.replacingOccurrences(of: "users/crossover/", with: "users/\(NSUserName())/")
        XCTAssertEqual(try String(contentsOf: copy.url.appending(path: local), encoding: .utf8), "Peat")
        XCTAssertNotNil(GameLauncher.steam.installedPin(in: copy))
    }

    func testProfileAliasPreservesExistingUsersAndOnlyChangesTheCopy() throws {
        let original = try makeBottle()
        let users = original.appending(path: "drive_c/users")
        try write("personal", to: users.appending(path: "local/existing.txt"))
        try review().apply()
        let copy = try store.get("Games")
        let copiedUsers = copy.driveC.appending(path: "users")
        try CrossOverLibrary.prepareProfile(in: copy.url, login: "local")
        XCTAssertEqual(try String(contentsOf: copiedUsers.appending(path: "local/existing.txt"), encoding: .utf8), "personal")
        try CrossOverLibrary.prepareProfile(in: copy.url, login: "player")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copiedUsers.appending(path: "player").path), "crossover")
        XCTAssertEqual(try String(contentsOf: copiedUsers.appending(path: "player/AppData/Local/game/save.dat"), encoding: .utf8), "original")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: users.path).sorted(), ["crossover", "local"])
    }

    func testFullCopyHasAnEstimateAndRejectsAnUnreviewedSizeChange() throws {
        let original = try makeBottle()
        let first = try review(full: true)
        XCTAssertFalse(try XCTUnwrap(first.environments.first).canClone)
        XCTAssertGreaterThan(try XCTUnwrap(first.fullCopyBytes), 0)
        XCTAssertNotNil(first.spaceIssue(free: nil))
        XCTAssertNotNil(first.spaceIssue(free: 0))
        XCTAssertNil(first.spaceIssue(free: first.fullCopyBytes))
        try write("a different length", to: original.appending(path: save))
        XCTAssertThrowsError(try first.apply()) { error in
            XCTAssertEqual(error as? LibraryImport.ReviewRequired, .sizeChanged)
        }
        XCTAssertFalse(fm.fileExists(atPath: peat.bottle("Games").path))
        let next = try review(full: true)
        var total: Int64 = 0
        try next.apply { total += $0 }
        XCTAssertEqual(total, next.fullCopyBytes)
        let copy = try store.get("Games")
        XCTAssertEqual(try String(contentsOf: copy.url.appending(path: save), encoding: .utf8), "a different length")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copy.driveC.appending(path: "users/crossover/Documents").path),
                       root.appending(path: "Mac/Documents").path)
        XCTAssertTrue(fm.fileExists(atPath: original.appending(path: "cxbottle.conf").path))
    }

    func testFullCopyRetainsWindowsJunctions() throws {
        let source = try makeBottle()
        let stub = source.appending(path: "drive_c/current?")
        try fm.createDirectory(at: stub, withIntermediateDirectories: false)
        let data = WineReparsePointTests.blob(tag: 0xA000000C, substitute: "version-1", relative: true)
        XCTAssertEqual(data.withUnsafeBytes {
            setxattr(stub.path, WineReparsePoint.attribute, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW)
        }, 0)
        try review(full: true).apply()
        let copy = try store.get("Games")
        XCTAssertEqual(WineReparsePoint.read(at: copy.driveC.appending(path: "current?"))?.target, "version-1")
    }

    func testMovingTheSourceDoesNotBreakTheCopyOrOfferItTwice() throws {
        let original = try makeBottle()
        try review().apply()
        let moved = root.appending(path: "Same bottle")
        try fm.moveItem(at: original, to: moved)
        XCTAssertEqual(try review(moved).alreadyImported, ["Same bottle"])
        let copy = try store.get("Games")
        XCTAssertTrue(copy.needsImportSetup)
        XCTAssertFalse(fm.fileExists(atPath: moved.appending(path: Bottle.setupMarkerName).path))
        try write("Peat", to: copy.url.appending(path: save))
        let duplicate = try store.duplicate("Games")
        XCTAssertNil(duplicate.settings.crossOver)
        XCTAssertTrue(duplicate.needsImportSetup)
        XCTAssertTrue(try store.delete("Games").isEmpty)
        XCTAssertEqual(try String(contentsOf: duplicate.driveC.appending(path: "alias"), encoding: .utf8), "Peat")
        XCTAssertEqual(try String(contentsOf: moved.appending(path: save), encoding: .utf8), "original")
        XCTAssertEqual(try review(moved).environments.map(\.id), ["Same bottle"])
    }

    func testPreviousLiveLinkAllowsReimportWithoutChangingOriginalSaves() throws {
        let original = try makeBottle()
        let linked = peat.bottle("Games")
        // Peat 0.5.0 kept settings locally and linked the whole Windows prefix.
        let settings = try BottleSettings(name: "Games", engineID: BundledData.shared.defaultEngine.id)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder.peat.encode(settings)) as? [String: Any])
        let identity = try JSONEncoder.peat.encode(ImportPrefix.Identity(original))
        json["crossOver"] = ["path": original.path, "mode": "link", "identity": try JSONSerialization.jsonObject(with: identity)]
        try write(JSONSerialization.data(withJSONObject: json), to: linked.appending(path: "bottle.json"))
        try fm.createSymbolicLink(at: linked.appending(path: ".crossover-prefix"), withDestinationURL: original)

        XCTAssertTrue(try store.list().isEmpty)
        XCTAssertEqual(try store.damaged().map(\.name), ["Games"])
        let replacement = try review()
        XCTAssertEqual(replacement.environments.map(\.name), ["Games (CrossOver)"])
        try replacement.apply()
        let copy = try store.get("Games (CrossOver)")
        try write("Peat save", to: copy.url.appending(path: save))
        XCTAssertTrue(try store.delete("Games").isEmpty)
        XCTAssertEqual(try String(contentsOf: original.appending(path: save), encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOf: copy.url.appending(path: save), encoding: .utf8), "Peat save")
    }

    func testAnImportRequiresItsOwnWindowsDrive() throws {
        let original = try makeBottle()
        try review().apply()
        let copy = try store.get("Games")
        try fm.moveItem(at: copy.driveC, to: root.appending(path: "offline"))
        XCTAssertThrowsError(try store.get("Games"))
        XCTAssertTrue(try store.list().isEmpty)
        XCTAssertEqual(try review().environments.map(\.id), ["Games"])
        try fm.createSymbolicLink(at: copy.driveC, withDestinationURL: original.appending(path: "drive_c"))
        XCTAssertThrowsError(try store.get("Games"))
        XCTAssertEqual(try store.damaged().map(\.name), ["Games"])
        XCTAssertTrue(try store.delete("Games").isEmpty)
        XCTAssertEqual(try String(contentsOf: original.appending(path: save), encoding: .utf8), "original")
    }

    func testInvalidTemplatesRedirectsAndUntrustedSettingsAreSkipped() throws {
        try makeBottle("32-bit", template: "win10")
        let bad = try makeBottle("Wrong CPU")
        try write(image(0xaa64), to: bad.appending(path: "drive_c/windows/system32/ntdll.dll"))
        let changed = try makeBottle("Redirect")
        try fm.removeItem(at: changed.appending(path: "system.reg"))
        try fm.createSymbolicLink(at: changed.appending(path: "system.reg"), withDestinationURL: bad.appending(path: "system.reg"))
        let shared = try makeBottle("Shared")
        try write("[Bottle]\nTemplate=win10_64\nSharedBottle=true\n", to: shared.appending(path: "cxbottle.conf"))
        let incomplete = try makeBottle("Incomplete")
        try fm.removeItem(at: incomplete.appending(path: "user.reg"))
        let misdirected = try makeBottle("External drive")
        try fm.removeItem(at: misdirected.appending(path: "dosdevices/c:"))
        try fm.createSymbolicLink(at: misdirected.appending(path: "dosdevices/c:"), withDestinationURL: bad.appending(path: "drive_c"))
        let fake = try makeBottle("Conflict")
        try write("{}", to: fake.appending(path: "bottle.json"))
        let all = try review()
        XCTAssertTrue(all.environments.isEmpty)
        XCTAssertEqual(all.unavailable.count, 7)
        XCTAssertEqual(all.reasons.count, 7)
        XCTAssertThrowsError(try all.apply())
        XCTAssertFalse(fm.fileExists(atPath: peat.home.path))
    }

    func testChangedSourceAndOverlappingFoldersFailClosed() throws {
        let first = try makeBottle()
        try makeBottle("Second")
        let checked = try review()
        XCTAssertThrowsError(try LibraryImport(source: .crossOver, home: bottles, destination: PeatPaths(home: first)))
        let alias = root.appending(path: "alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: first)
        let nested = PeatPaths(home: alias.appending(path: "new/Peat"))
        XCTAssertThrowsError(try LibraryImport(source: .crossOver, home: first, destination: nested))
        XCTAssertFalse(fm.fileExists(atPath: first.appending(path: "new").path))
        try fm.moveItem(at: first, to: root.appending(path: "moved"))
        try makeBottle()
        XCTAssertThrowsError(try checked.apply())
        XCTAssertTrue(try store.list().isEmpty)
    }

    func testCancellationDuringCopyDiscardsStagingAndKeepsSource() async throws {
        let original = try makeBottle()
        let selection = try review(full: true)
        let operation = Task.detached {
            try selection.apply { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await operation.value
            XCTFail("Cancelled transfer was published")
        } catch is CancellationError {}
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: peat.bottles.path), [])
        XCTAssertEqual(try String(contentsOf: original.appending(path: save), encoding: .utf8), "original")
    }

    func testLateCollisionDuringTransferPreservesExistingEnvironment() throws {
        try makeBottle("A")
        try makeBottle("B")
        let incoming = try review(full: true)
        let conflict = peat.bottle("B").appending(path: "existing")
        var collided = false
        XCTAssertThrowsError(try incoming.apply { _ in
            if !collided {
                collided = true
                try? self.write("existing", to: conflict)
            }
        })
        XCTAssertTrue(collided)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: peat.bottles.path), ["B"])
        XCTAssertEqual(try String(contentsOf: conflict, encoding: .utf8), "existing")
    }

    func testOnlySelectedRunningSourcesBlockImport() throws {
        let original = try makeBottle()
        try makeBottle("Second")
        let all = try review()
        let program = root.appending(path: "fixture.exe")
        try fm.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: program)
        let p = Process()
        p.executableURL = program
        p.arguments = ["30"]
        p.environment = ["WINEPREFIX": original.path]
        try p.run()
        defer { if p.isRunning { p.terminate() }; p.waitUntilExit() }
        XCTAssertThrowsError(try all.apply())
        XCTAssertThrowsError(try all.selecting(["Games"]).checkReady())
        XCTAssertNoThrow(try all.selecting(["Second"]).checkReady())
        XCTAssertTrue(try store.list().isEmpty)
    }
}
