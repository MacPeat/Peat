import XCTest
@testable import PeatKit

final class HighballLibraryImportTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: "Peat-import-\(UUID().uuidString)")
    private var highball: PeatPaths { PeatPaths(home: root.appending(path: "Highball")) }
    private var peat: PeatPaths { PeatPaths(home: root.appending(path: "Peat")) }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func write(_ value: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: url)
    }

    private func makeBottle(_ name: String = "Games", in paths: PeatPaths) throws -> Bottle {
        var settings = BottleSettings(name: name, engineID: "x64-crossover26.3-r35")
        settings.pins = [Pin(name: "Steam", path: "Program Files (x86)/Steam/steam.exe")]
        settings.recipes = ["steam", "age-of-empires-iv-anniversary-edition"]
        settings.advertiseAVX = true
        let bottle = Bottle(url: paths.bottle(name), settings: settings)
        let steam = bottle.driveC.appending(path: "Program Files (x86)/Steam")
        try write("program", to: steam.appending(path: "steam.exe"))
        try write("fake session", to: steam.appending(path: "config/loginusers.vdf"))
        try write(#""appid" "1466860" "name" "AoE IV" "StateFlags" "4" "installdir" "Age IV""#,
                  to: steam.appending(path: "steamapps/appmanifest_1466860.acf"))
        try write("game", to: steam.appending(path: "steamapps/common/Age IV/game.exe"))
        try write("registry", to: bottle.url.appending(path: "system.reg"))
        try FileManager.default.createDirectory(at: bottle.url.appending(path: "dosdevices"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: bottle.url.appending(path: "dosdevices/c:").path,
                                                  withDestinationPath: bottle.driveC.path)
        try bottle.save()
        return bottle
    }

    func testImportKeepsAnAlreadyInstalledHistoricalEngine() throws {
        let source = try makeBottle(in: highball)
        let id = source.settings.engineID
        let folder = peat.engine(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try BundledData.shared.manifestJSON(id).write(to: folder.appending(path: "manifest.json"))
        let review = try HighballLibrary(home: highball.home, destination: peat)
        XCTAssertEqual(review.environments.first?.engine.id, id)
        XCTAssertTrue(review.downloads.isEmpty)
    }

    func testIndependentCopyPreservesSessionsAndHistoryWithoutOverwritingPeat() throws {
        let source = try makeBottle(in: highball)
        let existing = try makeBottle(in: peat)
        let original = try Data(contentsOf: source.settingsURL)
        let existingSettings = try Data(contentsOf: existing.settingsURL)
        let history = LibraryStore(paths: highball)
        history.recordPlay(id: "steam:1466860", bottle: source.name)
        history.setRendererOverride(.dxmt, for: "steam:1466860")
        let pinID = try XCTUnwrap(source.settings.pins.first).id.uuidString
        history.setLaunchArguments(["-silent"], for: "pin:Games:\(pinID)")
        LibraryStore(paths: peat).setRendererOverride(.d3dmetal, for: "steam:1466860")
        let review = try HighballLibrary(home: highball.home, destination: peat)
        let item = try XCTUnwrap(review.environments.first)
        XCTAssertEqual(item.name, "Games (Highball)")
        XCTAssertEqual(item.engine.id, "x64-crossover26.3-r39", "A fresh import replaces a retired download within the same family")
        XCTAssertEqual(review.downloads.map(\.id), [item.engine.id])
        try XCTSkipUnless(item.canClone, "Needs a local APFS volume")
        try review.apply()
        let copy = try BottleStore(paths: peat).get(item.name)
        XCTAssertEqual(copy.url.path, peat.bottle(item.name).path)
        XCTAssertEqual(copy.settings.engineID, item.engine.id)
        XCTAssertFalse(copy.settings.engineVersionPinned)
        XCTAssertTrue(copy.settings.advertiseAVX)
        XCTAssertEqual(copy.settings.recipes, source.settings.recipes)
        XCTAssertEqual(SteamLibrary.games(in: copy).map(\.appid), [1466860])
        let file = "Program Files (x86)/Steam/config/loginusers.vdf"
        XCTAssertEqual(try Data(contentsOf: copy.driveC.appending(path: file)), Data("fake session".utf8))
        try write("changed session", to: copy.driveC.appending(path: file))
        XCTAssertEqual(try Data(contentsOf: source.driveC.appending(path: file)), Data("fake session".utf8))
        XCTAssertEqual(copy.url.appending(path: "dosdevices/c:").resolvingSymlinksInPath().path, copy.driveC.resolvingSymlinksInPath().path)
        XCTAssertEqual(try Data(contentsOf: source.settingsURL), original)
        XCTAssertEqual(try Data(contentsOf: existing.settingsURL), existingSettings)
        let merged = LibraryStore(paths: peat)
        XCTAssertEqual(merged.load()["steam:1466860"]?.bottle, item.name)
        XCTAssertEqual(merged.rendererOverrides()["steam:1466860"], .d3dmetal)
        XCTAssertEqual(merged.launchArguments()["pin:\(item.name):\(pinID)"], ["-silent"])
        XCTAssertEqual(try HighballLibrary(home: highball.home, destination: peat).alreadyImported, ["Games"])
    }

    func testCopyAndDuplicateKeepWindowsFilesAndAbsolutePinsLocal() throws {
        var source = try makeBottle(in: highball)
        source.settings.engineID = "x64-crossover26.3-aoe4-gptk4-r8"
        let program = "Program Files (x86)/Steam/steam.exe"
        source.settings.pins[0].path = source.driveC.appending(path: program).path
        try source.save()
        let original = try Data(contentsOf: source.settingsURL)
        let review = try HighballLibrary(home: highball.home, destination: peat)
        XCTAssertEqual(review.environments.first?.engine.id, try BundledData.shared.defaultEngine.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: peat.home.path))
        try review.apply()
        let store = BottleStore(paths: peat)
        var copy = try store.get("Games")
        XCTAssertEqual(copy.settings.pins.first?.path, copy.driveC.appending(path: program).path)
        try write("from Peat", to: copy.url.appending(path: "system.reg"))
        XCTAssertEqual(try String(contentsOf: source.url.appending(path: "system.reg"), encoding: .utf8), "registry")
        try write("from Highball", to: source.driveC.appending(path: "new.txt"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.driveC.appending(path: "new.txt").path))
        copy.settings.advertiseAVX = false
        try copy.save()
        let duplicate = try store.duplicate("Games")
        XCTAssertNil(duplicate.settings.highball)
        XCTAssertFalse(duplicate.settings.advertiseAVX)
        XCTAssertEqual(duplicate.settings.pins.first?.path, duplicate.driveC.appending(path: program).path)
        XCTAssertTrue(try store.delete("Games").isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(duplicate.settings.pins.first?.path)))
        XCTAssertEqual(try Data(contentsOf: source.settingsURL), original)
        XCTAssertEqual(try String(contentsOf: source.driveC.appending(path: "new.txt"), encoding: .utf8), "from Highball")
    }

    func testEpicInstallFollowsCopiedDriveAndKeepsStoreAccountsSeparate() throws {
        let source = try makeBottle("Hogwarts Legacy", in: highball)
        let install = source.driveC.appending(path: "Games/HogwartsLegacy")
        try write("game", to: install.appending(path: "game.exe"))
        let old = EpicStore(paths: highball).configDir
        try write("never import", to: old.appending(path: "user.json"))
        try write("manifest", to: old.appending(path: "manifests/game_Windows_1.manifest"))
        try write(#"{"game":{"app_name":"game","title":"Hogwarts Legacy","platform":"Windows","install_path":"\#(install.path)","version":"1"}}"#,
                  to: old.appending(path: "installed.json"))
        let epic = EpicStore(paths: peat)
        try write(#"{"other":{"install_path":"/tmp/unchanged"}}"#, to: epic.configDir.appending(path: "installed.json"))
        let review = try HighballLibrary(home: highball.home, destination: peat)
        try review.apply()
        let copy = try BottleStore(paths: peat).get(source.name)
        XCTAssertEqual(epic.installRecords()?["game"], copy.driveC.appending(path: "Games/HogwartsLegacy").path)
        XCTAssertEqual(epic.installRecords()?["other"], "/tmp/unchanged")
        XCTAssertEqual(epic.highballInstalls(in: [copy]).first?.game.app_title, "Hogwarts Legacy")
        XCTAssertNotNil(epic.installedManifest("game"))
        XCTAssertFalse(epic.isAuthenticated)
        XCTAssertEqual(EpicStore(paths: highball).installRecords()?["game"], install.path)
    }

    func testEpicCopyReplacesRetiredLiveLinkEvenWhenTheGameFolderIsShared() throws {
        let source = try makeBottle("Hogwarts Legacy", in: highball)
        let shared = root.appending(path: "CrossOver/HogwartsLegacy")
        try write("game", to: shared.appending(path: "HogwartsLegacy.exe"))
        let install = source.driveC.appending(path: "Games/HogwartsLegacy")
        try FileManager.default.createDirectory(at: install.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: install, withDestinationURL: shared)
        let old = EpicStore(paths: highball).configDir
        try write(#"{"game":{"app_name":"game","title":"Hogwarts Legacy","platform":"Windows","install_path":"\#(install.path)","save_path":"\#(source.driveC.path)/users/player/Saves","version":"2"}}"#,
                  to: old.appending(path: "installed.json"))
        try write("manifest", to: old.appending(path: "manifests/game_Windows_2.manifest"))

        // A pre-0.6 Live Link can still point at the source, but it no longer loads as a Peat environment.
        let legacy = peat.bottle(source.name).appending(path: ".highball-prefix")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: legacy, withDestinationURL: source.url)
        let epic = EpicStore(paths: peat)
        try write(#"{"game":{"app_name":"game","platform":"Windows","install_path":"\#(legacy.path)/drive_c/Games/HogwartsLegacy","version":"1"}}"#,
                  to: epic.configDir.appending(path: "installed.json"))
        let review = try HighballLibrary(home: highball.home, destination: peat)
        try review.apply()

        let copy = try BottleStore(paths: peat).get("Hogwarts Legacy (Highball)")
        let games = epic.highballInstalls(in: [copy])
        let imported = try XCTUnwrap(games.first)
        XCTAssertEqual(imported.record.install_path, copy.driveC.appending(path: "Games/HogwartsLegacy").path)
        XCTAssertEqual(imported.record.save_path, copy.driveC.appending(path: "users/player/Saves").path)
        XCTAssertEqual(imported.record.version, "2")
        XCTAssertNotNil(epic.installedManifest("game"))
        let items = LibraryIndex.build(bottles: [copy], steamByBottle: [:], epicOwned: games.map(\.game),
                                       epicInstalls: EpicStore.installMap(games.map(\.record)))
        let tile = try XCTUnwrap(items.first { $0.id == "epic:game" })
        XCTAssertTrue(tile.installed)
        XCTAssertEqual(tile.bottleName, copy.name)
        XCTAssertEqual(EpicStore(paths: highball).installRecords()?["game"], install.path)
    }

    func testAlreadyCopiedEpicGameRecoversAfterLiveLinkRemoval() throws {
        let source = try makeBottle("Hogwarts Legacy", in: highball)
        _ = try makeBottle(source.name, in: peat)
        let relative = "Games/HogwartsLegacy"
        let exe = "HogwartsLegacy.exe"
        try write("game", to: source.driveC.appending(path: relative).appending(path: exe))
        try HighballLibrary(home: highball.home, destination: peat).apply()
        let copy = try BottleStore(paths: peat).get("Hogwarts Legacy (Highball)")
        try FileManager.default.removeItem(at: highball.home)

        let legacy = peat.bottle(source.name).appending(path: ".highball-prefix/drive_c")
        let epic = EpicStore(paths: peat)
        let file = epic.configDir.appending(path: "installed.json")
        try write(#"{"game":{"app_name":"game","title":"Hogwarts Legacy","platform":"Windows","install_path":"\#(legacy.path)/\#(relative)","save_path":"\#(legacy.path)/users/player/Saves","executable":"\#(exe)","version":"1"}}"#,
                  to: file)
        XCTAssertTrue(epic.highballInstalls(in: [copy]).isEmpty)
        try EpicStore.withInstalledLock(epic.configDir) {
            XCTAssertThrowsError(try epic.repairHighballInstalls(in: [copy]))
        }
        try epic.repairHighballInstalls(in: [copy])
        let recovered = try XCTUnwrap(epic.highballInstalls(in: [copy]).first)
        XCTAssertEqual(recovered.record.install_path, copy.driveC.appending(path: relative).path)
        XCTAssertEqual(recovered.record.save_path, copy.driveC.appending(path: "users/player/Saves").path)
        XCTAssertEqual(recovered.record.version, "1")
        let repaired = try Data(contentsOf: file)
        try epic.repairHighballInstalls(in: [copy])
        XCTAssertEqual(try Data(contentsOf: file), repaired)
    }

    func testEpicImportAndRepairPreserveExistingInstallsAndSkipAmbiguousCopies() throws {
        let first = try makeBottle("First", in: highball)
        let second = try makeBottle("Second", in: highball)
        let other = try makeBottle("Other", in: peat)
        let game = "Games/Shared"
        for bottle in [first, second, other] {
            try write("game", to: bottle.driveC.appending(path: game).appending(path: "game.exe"))
        }
        let incoming = first.driveC.appending(path: game).path
        try write(#"{"game":{"app_name":"game","install_path":"\#(incoming)"},"mac":{"app_name":"mac","install_path":"\#(incoming)"}}"#,
                  to: EpicStore(paths: highball).configDir.appending(path: "installed.json"))
        let legacy = peat.bottle(first.name).appending(path: ".highball-prefix/drive_c").path
        let epic = EpicStore(paths: peat)
        let file = epic.configDir.appending(path: "installed.json")
        try write(#"""
        {
          "game":{"app_name":"game","install_path":"\#(other.driveC.path)/\#(game)"},
          "mac":{"app_name":"mac","platform":"Mac","install_path":"\#(legacy)/\#(game)","executable":"game.exe"},
          "ambiguous":{"app_name":"ambiguous","install_path":"\#(legacy)/\#(game)","executable":"game.exe"},
          "missing":{"app_name":"missing","install_path":"\#(legacy)/\#(game)","executable":"missing.exe"},
          "unknown":{"app_name":"unknown","install_path":"\#(legacy)/\#(game)"},
          "external":{"app_name":"external","install_path":"/tmp/Other/.highball-prefix/drive_c/\#(game)","executable":"game.exe"}
        }
        """#, to: file)
        let original = try Data(contentsOf: file)
        try HighballLibrary(home: highball.home, destination: peat).apply()
        XCTAssertEqual(try Data(contentsOf: file), original)
        let bottles = try BottleStore(paths: peat).list()
        try epic.repairHighballInstalls(in: bottles)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try epic.repairHighballInstalls(in: bottles.filter { $0.name != second.name })
        XCTAssertEqual(epic.installRecords()?["ambiguous"], peat.bottle(first.name).appending(path: "drive_c/\(game)").path)
        XCTAssertEqual(epic.installRecords()?["missing"], "\(legacy)/\(game)")
        XCTAssertEqual(epic.installRecords()?["unknown"], "\(legacy)/\(game)")
        XCTAssertEqual(epic.installRecords()?["external"], "/tmp/Other/.highball-prefix/drive_c/\(game)")
        XCTAssertEqual(epic.installRecords()?["mac"], "\(legacy)/\(game)")
        XCTAssertEqual(epic.installRecords()?["game"], other.driveC.appending(path: game).path)
    }

    func testOverlappingHomesAndLateCollisionsFailWithoutPartialImport() throws {
        _ = try makeBottle("First", in: highball)
        _ = try makeBottle("Last", in: highball)
        XCTAssertThrowsError(try HighballLibrary(home: highball.home, destination: highball))
        XCTAssertThrowsError(try HighballLibrary(home: highball.home, destination: PeatPaths(home: highball.bottles)))
        let review = try HighballLibrary(home: highball.home, destination: peat)
        let existing = try makeBottle("Last", in: peat)
        let original = try Data(contentsOf: existing.settingsURL)
        XCTAssertThrowsError(try review.apply())
        XCTAssertEqual(try BottleStore(paths: peat).list().map(\.name), ["Last"])
        XCTAssertEqual(try Data(contentsOf: existing.settingsURL), original)
    }

    func testSelectedFullCopyExcludesOtherEnvironmentsAndTheirPreferences() throws {
        var first = try makeBottle("First", in: highball)
        first.settings.environment["WINEPREFIX"] = first.url.path
        first.settings.pins[0].environment["WINEPREFIX"] = first.url.path
        first.settings.gameEnvironment["steam:1"] = ["WINEPREFIX": first.url.path, "GAME": "kept"]
        try first.save()
        try write(#""path" "Z:\\Volumes\\Extra\\SteamLibrary""#,
                  to: first.driveC.appending(path: "Program Files (x86)/Steam/config/libraryfolders.vdf"))
        let second = try makeBottle("Second", in: highball)
        let history = LibraryStore(paths: highball)
        history.recordPlay(id: "steam:1", bottle: first.name)
        history.recordPlay(id: "steam:2", bottle: second.name)
        history.setRendererOverride(.dxmt, for: "steam:2")
        history.setLaunchArguments(["-hidden"], for: "steam:2")
        history.setHidden(true, for: "steam:2")
        let library = try LibraryImport(source: .highball, home: highball.home, destination: peat, forceFullCopy: true)
        var choice = LibraryImport.Selection(library)
        choice.ids = [first.name]
        choice.trusted = true
        let selected = library.selecting(choice.ids)
        XCTAssertEqual(selected.environments.first?.sharedFolders, [#"Z:\Volumes\Extra\SteamLibrary"#])
        XCTAssertTrue(choice.canImport(selected))
        XCTAssertLessThan(try XCTUnwrap(selected.fullCopyBytes), try XCTUnwrap(library.fullCopyBytes))
        try selected.apply()
        let copy = try BottleStore(paths: peat).get(first.name)
        XCTAssertEqual(copy.settings.highball?.path, first.url.resolvingSymlinksInPath().path)
        XCTAssertNil(copy.settings.environment["WINEPREFIX"])
        XCTAssertNil(copy.settings.pins.first?.environment["WINEPREFIX"])
        XCTAssertEqual(copy.settings.gameEnvironment["steam:1"], ["GAME": "kept"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: peat.bottle(second.name).path))
        let merged = LibraryStore(paths: peat)
        XCTAssertEqual(merged.load()["steam:1"]?.bottle, first.name)
        XCTAssertNil(merged.load()["steam:2"])
        XCTAssertNil(merged.rendererOverrides()["steam:2"])
        XCTAssertNil(merged.launchArguments()["steam:2"])
        XCTAssertFalse(merged.hiddenIDs().contains("steam:2"))
    }

    func testChangedHighballSettingsRequireASecondReview() throws {
        var original = try makeBottle(in: highball)
        let snapshot = try HighballLibrary(home: highball.home, destination: peat)
        original.settings.dllOverrides = "new-setting"
        try original.save()
        XCTAssertThrowsError(try snapshot.apply())
        XCTAssertFalse(FileManager.default.fileExists(atPath: peat.home.path))
    }
}
