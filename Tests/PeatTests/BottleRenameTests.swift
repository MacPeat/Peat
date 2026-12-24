import XCTest
@testable import PeatKit

final class BottleRenameTests: XCTestCase {
    private let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: "Peat-rename-\(UUID())"))
    private var store: BottleStore { BottleStore(paths: paths) }
    private let fm = FileManager.default

    override func tearDownWithError() throws {
        if fm.fileExists(atPath: paths.home.path) { try fm.removeItem(at: paths.home) }
    }

    private func makeBottle(_ name: String = "Games") throws -> Bottle {
        var bottle = Bottle(url: paths.bottle(name), settings: BottleSettings(name: name, engineID: "test"))
        try fm.createDirectory(at: bottle.driveC, withIntermediateDirectories: true)
        try Data("saved".utf8).write(to: bottle.driveC.appending(path: "save.dat"))
        bottle.settings.rendererPackages = ["dxmt": "dxmt-1"]
        bottle.settings.engineVersionPinned = true
        bottle.settings.pins = [
            Pin(name: "Local", path: bottle.driveC.appending(path: "Game.exe").path),
            Pin(name: "Relative", path: "Games/Test/game.exe"),
            Pin(name: "Other", path: paths.bottle("Games 2").appending(path: "drive_c/game.exe").path)
        ]
        try bottle.save()
        return bottle
    }

    func testRenameKeepsTheSameDriveAndSettingsAndRebasesOnlyLocalPins() throws {
        var bottle = try makeBottle()
        let identity = try ImportPrefix.Identity(bottle.url)
        bottle.settings.highball = .init(path: "/original/Games", identity: identity)
        try bottle.save()
        try bottle.markImportSetupPending()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: bottle.settingsURL)) as? [String: Any])
        json["futureSetting"] = "untouched"
        try JSONSerialization.data(withJSONObject: json).write(to: bottle.settingsURL)

        let renamed = try store.rename("Games", to: "  Jeux 🎲  ")
        XCTAssertEqual(renamed.name, "Jeux 🎲")
        XCTAssertEqual(renamed.url, paths.bottle(renamed.name))
        XCTAssertEqual(try ImportPrefix.Identity(renamed.url), identity)
        XCTAssertEqual(try Data(contentsOf: renamed.driveC.appending(path: "save.dat")), Data("saved".utf8))
        XCTAssertFalse(ImportPrefix.exists(bottle.url))
        XCTAssertThrowsError(try store.get("Games"))
        let saved = try store.get(renamed.name)
        XCTAssertEqual(saved.name, renamed.name, "The settings must be correct before list() reconciles them")
        XCTAssertTrue(saved.needsImportSetup)
        XCTAssertEqual(saved.settings.highball, bottle.settings.highball)
        XCTAssertEqual(saved.settings.engineID, "test")
        XCTAssertTrue(saved.settings.engineVersionPinned)
        XCTAssertEqual(saved.settings.rendererPackages, bottle.settings.rendererPackages)
        XCTAssertEqual(saved.settings.pins.map(\.id), bottle.settings.pins.map(\.id))
        XCTAssertEqual(saved.settings.pins[0].path, saved.driveC.appending(path: "Game.exe").path)
        XCTAssertEqual(saved.settings.pins.dropFirst(), bottle.settings.pins.dropFirst())
        let updated = try JSONSerialization.jsonObject(with: Data(contentsOf: saved.settingsURL)) as? [String: Any]
        XCTAssertEqual(updated?["futureSetting"] as? String, "untouched")
        XCTAssertEqual(try store.list().map(\.name), [renamed.name])
        XCTAssertTrue(try store.damaged().isEmpty)
    }

    func testAbsoluteDriveMappingsStayLocalAndExternalDrivesStayExternal() throws {
        let bottle = try makeBottle()
        let devices = bottle.url.appending(path: "dosdevices")
        try fm.createDirectory(at: devices, withIntermediateDirectories: false)
        try fm.createSymbolicLink(atPath: devices.appending(path: "c:").path, withDestinationPath: bottle.driveC.path)
        try fm.createSymbolicLink(atPath: devices.appending(path: "d:").path, withDestinationPath: "/Volumes/Library")
        try fm.createSymbolicLink(atPath: devices.appending(path: "z:").path, withDestinationPath: "/")
        let renamed = try store.rename("Games", to: "Arcade")
        let drive = renamed.url.appending(path: "dosdevices/c:")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: drive.path), "../drive_c")
        XCTAssertEqual(try Data(contentsOf: drive.appending(path: "save.dat")), Data("saved".utf8))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: renamed.url.appending(path: "dosdevices/d:").path), "/Volumes/Library")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: renamed.url.appending(path: "dosdevices/z:").path), "/")
    }

    func testCaseOnlyRenameAndUnchangedName() throws {
        let bottle = try makeBottle()
        let before = try Data(contentsOf: bottle.settingsURL)
        XCTAssertEqual(try store.rename("Games", to: "  Games ").name, "Games")
        XCTAssertEqual(try Data(contentsOf: bottle.settingsURL), before)
        _ = try store.rename("Games", to: "games")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: paths.bottles.path), ["games"])
        XCTAssertEqual(try store.get("games").name, "games")
    }

    func testLegacySettingsOnALinkedLibraryDrive() throws {
        let external = paths.home.appending(path: "External")
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: paths.bottles, withDestinationURL: external)
        var bottle = try makeBottle()
        bottle.settings.pins[0].path = external.appending(path: "Games/drive_c/Game.exe").path
        try bottle.save()
        try fm.moveItem(at: bottle.settingsURL, to: bottle.url.appending(path: "gin.json"))
        let renamed = try store.rename("Games", to: "Arcade")
        XCTAssertEqual(try store.list().map(\.name), ["Arcade"])
        XCTAssertTrue(ImportPrefix.isLink(paths.bottles))
        XCTAssertTrue(ImportPrefix.isFile(external.appending(path: "Arcade/bottle.json")))
        XCTAssertEqual(try store.get("Arcade").settings.pins[0].path, renamed.driveC.appending(path: "Game.exe").path)
    }

    func testInvalidNamesAndOccupiedEntriesLeaveBothSidesUntouched() throws {
        let bottle = try makeBottle(), other = try makeBottle("Taken")
        let before = try Data(contentsOf: bottle.settingsURL), occupied = try Data(contentsOf: other.settingsURL)
        try fm.createDirectory(at: paths.bottle("Empty"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(atPath: paths.bottle("Link").path, withDestinationPath: "missing")
        for name in ["", "  ", ".", "..", ".hidden", "dot.", "invalid:", "../other", "a/b", "a\0b",
                     String(repeating: "A", count: 65), "Taken", " Empty ", "Link"] {
            XCTAssertThrowsError(try store.rename("Games", to: name), name)
        }
        for name in ["../bottles/Games", "Games/.", "Missing", "Empty", "Link"] {
            XCTAssertThrowsError(try store.rename(name, to: "New"), name)
        }
        XCTAssertFalse(ImportPrefix.exists(paths.bottle("New")))
        XCTAssertEqual(try Data(contentsOf: bottle.settingsURL), before)
        XCTAssertEqual(try Data(contentsOf: other.settingsURL), occupied)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: paths.bottle("Empty").path).isEmpty)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: paths.bottle("Link").path), "missing")
    }

    func testProgramPreferencesAndLastPlayedEnvironmentFollowTheRename() throws {
        let bottle = try makeBottle()
        let uuid = bottle.settings.pins[0].id.uuidString
        let old = "pin:Games:\(uuid)", new = "pin:Arcade:\(uuid)"
        let library = LibraryStore(paths: paths)
        library.recordPlay(id: "steam:1", bottle: "Games")
        library.recordPlay(id: "steam:2", bottle: "Games 2")
        library.recordPlay(id: old, bottle: "Games")
        let date = library.load()[old]?.lastPlayedAt
        library.setRendererOverride(.dxmt, for: old, version: .pinned("dxmt-1"))
        library.setLaunchArguments(["-fullscreen"], for: old)
        library.setDisplay("display", for: old)
        library.setHidden(true, for: old)
        try NameStore(paths: paths).setName("Custom", for: old)
        let accounts = paths.home.appending(path: "steam-accounts.json")
        try Data(#"{"seen":{"Games":[1],"Games 2":[2]},"added":{"1":4}}"#.utf8).write(to: accounts)

        _ = try store.rename("Games", to: "Arcade")
        XCTAssertNil(library.load()[old])
        XCTAssertEqual(library.load()[new]?.lastPlayedAt, date)
        XCTAssertEqual(library.load()[new]?.bottle, "Arcade")
        XCTAssertEqual(library.load()["steam:1"]?.bottle, "Arcade")
        XCTAssertEqual(library.load()["steam:2"]?.bottle, "Games 2")
        XCTAssertEqual(library.rendererOverrides(), [new: .dxmt])
        XCTAssertEqual(library.rendererPreferences()[new]?.version, .pinned("dxmt-1"))
        XCTAssertEqual(library.launchArguments(), [new: ["-fullscreen"]])
        XCTAssertEqual(library.displayChoices(), [new: "display"])
        XCTAssertEqual(library.hiddenIDs(), [new])
        XCTAssertEqual(NameStore(paths: paths).name(for: new), "Custom")
        let book = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: accounts)) as? [String: Any])
        XCTAssertEqual(book["seen"] as? [String: [Int]], ["Arcade": [1], "Games 2": [2]])
        XCTAssertEqual(book["added"] as? [String: Int], ["1": 4])
    }

    func testEpicInstallAndSavePathsFollowOnlyTheirOwnEnvironment() throws {
        let bottle = try makeBottle()
        let epic = EpicStore(paths: paths)
        try fm.createDirectory(at: epic.configDir, withIntermediateDirectories: true)
        let file = epic.configDir.appending(path: "installed.json")
        let other = paths.bottle("Games 2").appending(path: "drive_c/Games/other").path
        let records = ["game": ["install_path": bottle.driveC.appending(path: "Games/app").path,
                                "save_path": bottle.driveC.appending(path: "users/user/Saves").path, "version": "1"],
                       "other": ["install_path": other, "save_path": "/Volumes/Saves"]]
        try JSONSerialization.data(withJSONObject: records).write(to: file)
        let cache = paths.home.appending(path: "library-cache.json")
        let cached = ["epicInstalls": records.compactMapValues { $0["install_path"] }, "epicMacInstalls": ["mac": "/Applications/Game.app"]]
        try JSONSerialization.data(withJSONObject: cached).write(to: cache)
        try epic.saveRecord("game")
        let result = try store.rename("Games", to: "Arcade")
        let updated = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: String]])
        XCTAssertEqual(updated["game"]?["install_path"], result.driveC.appending(path: "Games/app").path)
        XCTAssertEqual(updated["game"]?["save_path"], result.driveC.appending(path: "users/user/Saves").path)
        XCTAssertEqual(updated["game"]?["version"], "1")
        XCTAssertEqual(updated["other"], records["other"])
        XCTAssertEqual(epic.savedInstallPath("game"), updated["game"]?["install_path"])
        let offline = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: cache)) as? [String: [String: String]])
        XCTAssertEqual(offline["epicInstalls"], epic.installRecords())
        XCTAssertEqual(offline["epicMacInstalls"], cached["epicMacInstalls"])
    }

    func testLockedSettingsRollBackTheFolderAndHistory() throws {
        let bottle = try makeBottle()
        let library = LibraryStore(paths: paths)
        library.recordPlay(id: "steam:1", bottle: bottle.name)
        let before = try Data(contentsOf: library.fileURL)
        try fm.setAttributes([.immutable: true], ofItemAtPath: bottle.settingsURL.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: bottle.settingsURL.path) }
        XCTAssertThrowsError(try store.rename("Games", to: "Arcade"))
        XCTAssertEqual(try store.get("Games").name, "Games")
        XCTAssertFalse(ImportPrefix.exists(paths.bottle("Arcade")))
        XCTAssertEqual(try Data(contentsOf: library.fileURL), before)
    }

    func testUnreadableHistoryAndBusyEpicStoreNeverStartTheMove() throws {
        let bottle = try makeBottle()
        let library = LibraryStore(paths: paths)
        let broken = Data("{".utf8)
        try broken.write(to: library.fileURL)
        XCTAssertThrowsError(try store.rename("Games", to: "Arcade"))
        XCTAssertEqual(try Data(contentsOf: library.fileURL), broken)
        try fm.removeItem(at: library.fileURL)
        let epic = EpicStore(paths: paths)
        try EpicStore.withInstalledLock(epic.configDir) {
            XCTAssertThrowsError(try store.rename("Games", to: "Arcade"))
        }
        XCTAssertEqual(try store.get("Games").name, bottle.name)
        XCTAssertFalse(ImportPrefix.exists(paths.bottle("Arcade")))
    }

    func testRunningOrLinkedEnvironmentStaysInPlace() throws {
        let bottle = try makeBottle()
        let lock = try MetalVRLock.session(in: bottle.url).acquire()
        XCTAssertThrowsError(try store.rename("Games", to: "Arcade"))
        try lock.close()
        try fm.createSymbolicLink(at: paths.bottle("Alias"), withDestinationURL: bottle.url)
        XCTAssertThrowsError(try store.rename("Alias", to: "Arcade"))
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["30"]
        child.currentDirectoryURL = bottle.driveC
        try child.run()
        defer { child.terminate(); child.waitUntilExit() }
        XCTAssertThrowsError(try store.rename("Games", to: "Arcade"))
        XCTAssertTrue(child.isRunning)
        XCTAssertEqual(try store.get("Games").name, "Games")
        XCTAssertFalse(ImportPrefix.exists(paths.bottle("Arcade")))
    }
}
