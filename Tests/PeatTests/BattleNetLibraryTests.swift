import XCTest
@testable import PeatKit

/// Battle.net games in the library (highball#417): the update agent's product.db read without a
/// schema library, the client's aggregate.json, the launch Battle.net's own shortcuts use, and the
/// tile the library builds. product-client-only.db is the file from a real environment on this
/// project's test Mac, with Battle.net installed and no game (2026-10-29). The game records are
/// built here field by field in the same layout, because no game was installed on that Mac.
final class BattleNetLibraryTests: XCTestCase {
    // MARK: A protocol buffer writer for fixtures

    private enum PB {
        static func varint(_ value: UInt64) -> [UInt8] {
            var v = value, out: [UInt8] = []
            repeat {
                var b = UInt8(v & 0x7F); v >>= 7
                if v != 0 { b |= 0x80 }
                out.append(b)
            } while v != 0
            return out
        }
        static func field(_ n: Int, _ v: UInt64) -> [UInt8] { varint(UInt64(n << 3)) + varint(v) }
        static func field(_ n: Int, _ bytes: [UInt8]) -> [UInt8] { varint(UInt64(n << 3 | 2)) + varint(UInt64(bytes.count)) + bytes }
        static func field(_ n: Int, _ s: String) -> [UInt8] { field(n, Array(s.utf8)) }
    }

    /// One install record as the agent writes it: uid, product code, settings (install path,
    /// region), cached state (base state: installed, playable, version; a backfill progress
    /// holding a double; update progress with the build's total bytes), operations.
    private func record(uid: String, code: String, path: String, installed: Bool = true, playable: Bool = true,
                        updateComplete: Bool = true, version: String = "1.0.0.1", bytes: UInt64 = 0) -> [UInt8] {
        let settings = PB.field(1, path) + PB.field(2, "us") + PB.field(3, 0) + PB.field(6, "enUS")
        let base = PB.field(1, installed ? 1 : 0) + PB.field(2, playable ? 1 : 0) + PB.field(3, updateComplete ? 1 : 0) + PB.field(7, version)
            + PB.field(10, "")
        let backfill = [0x09] + [UInt8](repeating: 0, count: 6) + [0xF0, 0x3F]        // field 1, double 1.0
        let update = PB.field(4, bytes)
        let cached = PB.field(1, base) + PB.field(2, backfill) + PB.field(4, update)
        return PB.field(1, PB.field(1, uid) + PB.field(2, code) + PB.field(3, settings) + PB.field(4, cached)
                        + PB.field(5, PB.field(2, 0x7FFF_FFFF)) + PB.field(6, "") + PB.field(7, 0))
    }

    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appending(path: "hb-bnet-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func bottle(_ name: String = "Games") throws -> Bottle {
        let b = Bottle(url: tmp.appending(path: "bottles/\(name)", directoryHint: .isDirectory),
                       settings: BottleSettings(name: name, engineID: "e"))
        try FileManager.default.createDirectory(at: BattleNetLibrary.agentDirectory(of: b), withIntermediateDirectories: true)
        return b
    }

    @discardableResult
    private func folder(_ relative: String, in b: Bottle, files: [String] = []) throws -> URL {
        let url = b.driveC.appending(path: relative, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for f in files { try Data("MZ".utf8).write(to: url.appending(path: f)) }
        return url
    }

    private func write(_ bytes: [UInt8], aggregate: String? = nil, to b: Bottle) throws {
        let agent = BattleNetLibrary.agentDirectory(of: b)
        try Data(bytes).write(to: agent.appending(path: "product.db"))
        if let aggregate { try Data(aggregate.utf8).write(to: agent.appending(path: "aggregate.json")) }
    }

    private var clientRecords: [UInt8] {
        record(uid: "agent", code: "agent", path: "C:/ProgramData/Battle.net/Agent", playable: false)
            + record(uid: "battle.net", code: "bna", path: "C:/Program Files (x86)/Battle.net")
    }

    // MARK: product.db

    func testRealProductDBWithOnlyTheClientHasNoGames() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/battlenet/product-client-only.db")
        let installs = try ProductDB.installs(in: Data(contentsOf: fixture))
        XCTAssertEqual(installs.map(\.productCode), ["agent", "bna"])
        let client = try XCTUnwrap(installs.last)
        XCTAssertEqual(client.uid, "battle.net")
        XCTAssertEqual(client.installPath, "C:/Program Files (x86)/Battle.net")
        XCTAssertEqual(client.version, "2.52.11.17778")
        XCTAssertTrue(client.installed)
        XCTAssertTrue(client.playable)
        XCTAssertFalse(installs[0].playable, "the agent is installed but never playable")

        let b = try bottle()
        try folder("Program Files (x86)/Battle.net", in: b, files: ["Battle.net Launcher.exe"])
        try FileManager.default.copyItem(at: fixture, to: BattleNetLibrary.agentDirectory(of: b).appending(path: "product.db"))
        try Data(#"{"installed": []}"#.utf8).write(to: BattleNetLibrary.agentDirectory(of: b).appending(path: "aggregate.json"))
        XCTAssertEqual(BattleNetLibrary.games(in: b), [], "the agent and the client are not games")
        XCTAssertEqual(BattleNetLibrary.client(in: b)?.lastPathComponent, "Battle.net Launcher.exe")
    }

    func testInstalledGamesComeFromProductDBAndTheClientsList() throws {
        let b = try bottle()
        let ow = try folder("Program Files (x86)/Overwatch", in: b, files: ["Overwatch Launcher.exe"])
        try folder("Program Files (x86)/Overwatch/_retail_", in: b, files: ["Overwatch.exe"])
        let hs = try folder("Program Files (x86)/Hearthstone", in: b, files: ["Hearthstone Beta Launcher.exe", "Hearthstone.exe"])
        try folder("Program Files (x86)/Diablo IV", in: b)
        try folder("Program Files (x86)/StarCraft", in: b)                         // first download
        let db = clientRecords
            + record(uid: "prometheus", code: "pro", path: "C:/Program Files (x86)/Overwatch", version: "2.19.0.0.143071", bytes: 52_000_000_000)
            + record(uid: "hs_beta", code: "hsb", path: "C:\\Program Files (x86)\\Hearthstone", bytes: 4_000_000_000)
            + record(uid: "fenris", code: "fenris", path: "C:/Program Files (x86)/Diablo IV", playable: false)
            + record(uid: "s1", code: "s1", path: "C:/Program Files (x86)/StarCraft", installed: false, playable: false)
            + record(uid: "osi", code: "osi", path: "C:/Program Files (x86)/Diablo II Resurrected")   // folder deleted
        // The client's list, in the shape it writes: Hearthstone named, its launcher, art and last play.
        let aggregate = """
            {"installed": [
              {"product_id": "hsb", "name": "Hearthstone", "icon_index": 0,
               "icon_path": "C:/Program Files (x86)/Hearthstone/Hearthstone Beta Launcher.exe",
               "launch_uri": "battlenet://game/hsb", "last_played_timestamp": 1786266760000,
               "box_art_uri": "https://bnetxboxassets.akamaized.net/hsb/box-enUS.webp",
               "logo_art_uri": "https://bnetxboxassets.akamaized.net/hsb/logo-enUS.webp"},
              {"product_id": "fenris", "name": "Diablo IV", "icon_path": "C:/Program Files (x86)/Diablo IV/Diablo IV Launcher.exe"}
            ]}
            """
        try write(db, aggregate: aggregate, to: b)

        let games = BattleNetLibrary.games(in: b)
        XCTAssertEqual(games.map(\.productCode), ["fenris", "hsb", "pro"], "installed with a folder, by title")
        XCTAssertEqual(games.filter(\.isPlayable).map(\.productCode), ["hsb", "pro"])
        let hsb = try XCTUnwrap(games.first { $0.productCode == "hsb" })
        XCTAssertEqual(hsb.title, "Hearthstone")
        XCTAssertEqual(hsb.uid, "hs_beta")
        XCTAssertEqual(hsb.folder.path, hs.path, "backslashes too")
        XCTAssertEqual(hsb.launcher?.lastPathComponent, "Hearthstone Beta Launcher.exe")
        XCTAssertEqual(hsb.lastPlayed, Date(timeIntervalSince1970: 1_786_266_760))
        XCTAssertEqual(hsb.boxArt?.absoluteString, "https://bnetxboxassets.akamaized.net/hsb/box-enUS.webp")
        XCTAssertEqual(hsb.sizeOnDisk, 4_000_000_000)
        let pro = try XCTUnwrap(games.first { $0.productCode == "pro" })
        XCTAssertEqual(pro.title, "Overwatch", "the folder's name when the client's list has none")
        XCTAssertEqual(pro.launcher?.path, ow.appending(path: "Overwatch Launcher.exe").path, "the one launcher in the folder")
        XCTAssertEqual(pro.version, "2.19.0.0.143071")
        XCTAssertNil(pro.lastPlayed)
        XCTAssertNil(pro.boxArt)
        XCTAssertEqual(pro.libraryID, "battlenet:pro")
    }

    func testEditionsSharingAFolderAreToldApart() throws {
        let b = try bottle()
        try folder("Program Files (x86)/World of Warcraft", in: b, files: ["World of Warcraft Launcher.exe"])
        func editions(classicPlayable: Bool) throws -> [BattleNetGame] {
            let path = "C:/Program Files (x86)/World of Warcraft"
            try write(clientRecords + record(uid: "wow", code: "wow", path: path)
                      + record(uid: "wow_classic", code: "wow_classic", path: path, playable: classicPlayable), to: b)
            return BattleNetLibrary.games(in: b)
        }
        let games = try editions(classicPlayable: true)
        XCTAssertEqual(Set(games.map(\.title)), ["World of Warcraft (wow)", "World of Warcraft (wow_classic)"])
        XCTAssertEqual(Set(games.compactMap { $0.launcher?.lastPathComponent }), ["World of Warcraft Launcher.exe"])
        XCTAssertEqual(Set(games.compactMap { BattleNetLibrary.launch($0, client: nil)?.arguments }), [["--productcode=wow"], ["--productcode=wow_classic"]],
                       "one launcher, the product code picks the edition, as Blizzard's own shortcuts do")
        let client = b.driveC.appending(path: "Battle.net Launcher.exe")
        let commands = games.compactMap { BattleNetLibrary.launch($0, client: client)?.arguments }
        XCTAssertEqual(Set(commands), [["--exec=launch WoW"], ["--exec=launch WoWC"]])
        let updating = try editions(classicPlayable: false)
        XCTAssertEqual(updating.map(\.title), games.map(\.title))
        XCTAssertEqual(updating.filter(\.isPlayable).map(\.productCode), ["wow"])
        XCTAssertEqual(updating.compactMap { BattleNetLibrary.launch($0, client: nil)?.arguments }, [["--productcode=wow"]])
    }

    func testAnyOtherDriveLetterFollowsTheEnvironmentsLink() throws {
        let b = try bottle()
        let external = tmp.appending(path: "External", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: external.appending(path: "Games/Diablo IV"), withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: external.appending(path: "Games/Diablo IV/Diablo IV Launcher.exe"))
        try FileManager.default.createDirectory(at: b.url.appending(path: "dosdevices"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: b.url.appending(path: "dosdevices/d:"), withDestinationURL: external)
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: "D:/Games/Diablo IV"), to: b)
        let game = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        XCTAssertEqual(game.folder.resolvingSymlinksInPath().path, external.appending(path: "Games/Diablo IV").resolvingSymlinksInPath().path)
        XCTAssertEqual(game.launcher?.lastPathComponent, "Diablo IV Launcher.exe")
        XCTAssertNil(BattleNetLibrary.macURL(forWindowsPath: "Games/Diablo IV", in: b), "no drive letter, no guess")
    }

    func testDamagedOrMissingRecordsAreNoGames() throws {
        let b = try bottle()
        XCTAssertEqual(BattleNetLibrary.games(in: b), [], "no product.db")
        try folder("Program Files (x86)/Overwatch", in: b)
        let whole = clientRecords + record(uid: "prometheus", code: "pro", path: "C:/Program Files (x86)/Overwatch")
        try write(Array(whole.dropLast(3)), to: b)
        XCTAssertThrowsError(try ProductDB.installs(in: Data(whole.dropLast(3))))
        XCTAssertEqual(BattleNetLibrary.games(in: b), [], "a file cut short reads as nothing, never as half a list")
        try write(whole, aggregate: "not json", to: b)
        XCTAssertEqual(BattleNetLibrary.games(in: b).map(\.title), ["Overwatch"], "an unreadable list only loses the extras")
    }

    func testProtobufSkipsEveryWireTypeItDoesNotNeed() throws {
        let bytes = PB.field(1, 150) + [0x11] + [UInt8](repeating: 1, count: 8) + PB.field(3, "x") + [0x25, 1, 0, 0, 0]
        let fields = try Protobuf.fields(in: bytes)
        XCTAssertEqual(fields.map { $0.0 }, [1, 2, 3, 4])
        XCTAssertEqual(fields[0].1, .varint(150))
        XCTAssertEqual(fields[1].1, .fixed64(0x0101_0101_0101_0101))
        XCTAssertEqual(fields[2].1, .bytes(Array("x".utf8)))
        XCTAssertEqual(fields[3].1, .fixed32(1))
        XCTAssertThrowsError(try Protobuf.fields(in: [0x0B]), "a group is not something the agent writes")
        XCTAssertThrowsError(try Protobuf.fields(in: [0x0A, 0x05, 0x61]), "a length past the end")
    }

    // MARK: Play

    func testClientWorkaroundsFollowOnlyBattleNetAndRegisteredGameShortcuts() throws {
        let b = try bottle()
        let game = try folder("Program Files (x86)/Diablo IV", in: b, files: ["Diablo IV Launcher.exe", "Diablo IV.exe"])
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: "C:/Program Files (x86)/Diablo IV"), to: b)
        let diablo = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        let launch = try XCTUnwrap(BattleNetLibrary.launch(diablo, client: nil))
        XCTAssertEqual(launch.arguments, ["--productcode=fenris"])
        XCTAssertTrue(BattleNetLibrary.startsClient(launch.executable, arguments: launch.arguments, in: b))
        XCTAssertTrue(BattleNetLibrary.startsClient(launch.executable, arguments: [], in: b))
        for name in ["BATTLE.NET LAUNCHER.EXE", "Battle.net.18142/Battle.net.exe", "Battle.net-Setup.exe"] {
            XCTAssertTrue(BattleNetLibrary.startsClient(b.driveC.appending(path: name), arguments: [], in: b))
        }
        for url in [game.appending(path: "Diablo IV.exe"), b.driveC.appending(path: "Diablo IV Launcher.exe"),
                    b.driveC.appending(path: "Agent.exe"), b.driveC.appending(path: "Other Launcher.exe")] {
            XCTAssertFalse(BattleNetLibrary.startsClient(url, arguments: launch.arguments, in: b), url.path)
        }
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: "C:/Program Files (x86)/Diablo IV", playable: false), to: b)
        let pending = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        XCTAssertFalse(pending.isPlayable)
        XCTAssertNil(BattleNetLibrary.launch(pending, client: b.driveC.appending(path: "Battle.net.exe")))
        XCTAssertTrue(BattleNetLibrary.startsClient(launch.executable, arguments: launch.arguments, in: b))
        try write(clientRecords, to: b)
        XCTAssertFalse(BattleNetLibrary.startsClient(launch.executable, arguments: launch.arguments, in: b))
    }

    func testLauncherDefaultsRespectExplicitOverridesAndDoNotReplaySavedPinSettingsOnGamePlay() throws {
        var b = try bottle()
        b.settings.environment["WINE_LARGE_ADDRESS_AWARE"] = "0"
        b.settings.pins = [Pin(name: "Battle.net", path: "Battle.net Launcher.exe", environment: ["CLIENT_ONLY": "yes"])]
        let defaults = BattleNetLibrary.launchEnvironment(in: b, extra: [:])
        XCTAssertEqual(defaults, ["WINE_SIMULATE_WRITECOPY": "1"])
        let explicit = ["WINE_SIMULATE_WRITECOPY": "0", "GAME_ONLY": "yes"]
        XCTAssertEqual(BattleNetLibrary.launchEnvironment(in: b, extra: explicit), explicit)
        XCTAssertEqual(b.settings.environment, ["WINE_LARGE_ADDRESS_AWARE": "0"])
        XCTAssertTrue(b.settings.recipes.isEmpty)
    }

    func testPlayUsesTheClientForKnownProductsAndKeepsTheFallbackForUnknownEditions() throws {
        let b = try bottle()
        let client = try folder("Program Files (x86)/Battle.net", in: b, files: ["Battle.net Launcher.exe", "Battle.net.exe"])
        try folder("Program Files (x86)/Overwatch", in: b, files: ["Overwatch Launcher.exe"])
        try folder("Program Files (x86)/Some Game", in: b, files: ["Game.exe"])
        try write(clientRecords + record(uid: "prometheus", code: "pro", path: "C:/Program Files (x86)/Overwatch")
                  + record(uid: "zzz", code: "zzz", path: "C:/Program Files (x86)/Some Game"), to: b)
        let games = BattleNetLibrary.games(in: b)
        let bnet = BattleNetLibrary.client(in: b)
        XCTAssertEqual(bnet?.path, client.appending(path: "Battle.net Launcher.exe").path, "the client's own record, the launcher the recipe pins")
        let pro = try XCTUnwrap(BattleNetLibrary.launch(try XCTUnwrap(games.first { $0.productCode == "pro" }), client: bnet))
        XCTAssertEqual(pro.executable, bnet)
        XCTAssertEqual(pro.arguments, ["--exec=launch Pro"])
        XCTAssertEqual(pro.route, .clientCommand)
        XCTAssertFalse(pro.throughClient)
        let other = try XCTUnwrap(games.first { $0.productCode == "zzz" })
        XCTAssertNil(other.launcher)
        XCTAssertEqual(BattleNetLibrary.launch(other, client: bnet), .init(executable: bnet!, arguments: [], route: .openClient),
                       "without a launcher of its own, Battle.net opens and its Play starts the game")
        XCTAssertNil(BattleNetLibrary.launch(other, client: nil))
    }

    func testTheLaunchCatalogUsesExactProductCodesEvenWithoutTheGamesOwnShortcut() throws {
        let b = try bottle()
        let client = b.driveC.appending(path: "Battle.net Launcher.exe")
        for (code, target) in ["hsb": "WTCG", "osi": "OSI", "d3": "D3", "hero": "Hero",
                               "s1": "S1", "s2": "S2", "w3": "W3", "gryphon": "GRY", "wowf": "WoWF"] {
            let game = BattleNetGame(productCode: code, uid: "other", title: "Any localized title",
                                     installPath: "C:/Games", folder: b.driveC, launcher: nil)
            let launch = try XCTUnwrap(BattleNetLibrary.launch(game, client: client))
            XCTAssertEqual(launch.route, .clientCommand)
            XCTAssertEqual(launch.arguments, ["--exec=launch \(target)"])
        }
    }

    func testPlayRequestsTheRetailProgramFromTheClientWithoutReregisteringDiablo() throws {
        let b = try bottle()
        try folder("Program Files (x86)/Battle.net", in: b, files: ["Battle.net Launcher.exe", "Battle.net.exe"])
        try folder("Games/Diablo IV", in: b, files: ["Diablo IV Launcher.exe"])
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: "C:/Games/Diablo IV"), to: b)
        let game = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        let client = try XCTUnwrap(BattleNetLibrary.client(in: b))
        let launch = try XCTUnwrap(BattleNetLibrary.launch(game, client: client))
        XCTAssertEqual(launch.route, .clientCommand)
        XCTAssertEqual(launch.executable.lastPathComponent, "Battle.net Launcher.exe")
        XCTAssertEqual(launch.arguments, ["--exec=launch Fen"], "One argv field, without embedded shell quoting")
        XCTAssertFalse(launch.throughClient)
        XCTAssertEqual(BattleNetLibrary.launch(game, client: nil)?.route, .shortcut)
        let ptr = BattleNetGame(productCode: "fenris_ptr", uid: "fenris_ptr", title: game.title,
                               installPath: game.installPath, folder: game.folder, launcher: game.launcher)
        XCTAssertEqual(BattleNetLibrary.launch(ptr, client: client)?.arguments, ["--productcode=fenris_ptr"])
    }

    func testPlayAfterTheClientSignsInAndFinishesAnAutomaticUpdateIsSentExactlyOnce() {
        var play = BattleNetPlay()
        let now = Date()
        XCTAssertEqual(play.advance(.closed, now: now), .openClient)
        XCTAssertEqual(play.advance(.closed, now: now), .waitForClient)
        XCTAssertEqual(play.advance(.starting, now: now), .waitForClient)
        XCTAssertEqual(play.advance(.ready, now: now), .waitForClient)
        XCTAssertEqual(play.advance(.ready, now: now), .waitForClient, "A shortcut exit can cause two immediate polls")
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(2)), .waitForClient)
        XCTAssertEqual(play.advance(.updating, now: now.addingTimeInterval(4)), .waitForUpdate)
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(18)), .waitForClient)
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(20)), .sendPlay)
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(22)), .waitForGame)
        XCTAssertEqual(play.advance(.closed, now: now.addingTimeInterval(24)), .waitForGame)
    }

    func testAnOpenClientIsReusedAndManualPlayOrClosingTheClientRetiresTheRequest() {
        let now = Date()
        var warm = BattleNetPlay()
        XCTAssertEqual(warm.advance(.ready, now: now), .waitForClient)
        XCTAssertEqual(warm.advance(.ready, now: now.addingTimeInterval(2)), .sendPlay)
        var manual = BattleNetPlay()
        XCTAssertEqual(manual.advance(.updating, now: now), .waitForUpdate)
        XCTAssertEqual(manual.advance(.launching, now: now), .waitForGame)
        XCTAssertEqual(manual.advance(.ready, now: now.addingTimeInterval(8)), .waitForGame)
        var closed = BattleNetPlay()
        XCTAssertEqual(closed.advance(.starting, now: now), .waitForClient)
        XCTAssertEqual(closed.advance(.closed, now: now), .cancelled)
        XCTAssertEqual(closed.advance(.ready, now: now.addingTimeInterval(8)), .cancelled)
    }

    func testColdClientCanStartWithNoUpdateAfterItsInitialScan() {
        var play = BattleNetPlay()
        let now = Date()
        XCTAssertEqual(play.advance(.closed, now: now), .openClient)
        XCTAssertEqual(play.advance(.ready, now: now), .waitForClient)
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(4)), .waitForClient)
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(6)), .sendPlay)
        XCTAssertEqual(play.advance(.ready, now: now.addingTimeInterval(8)), .waitForGame)
    }

    func testOpeningBattleNetForAnUpdateCarriesOnlyThatGamesAppliedRecipe() throws {
        var settings = try bottle().settings
        let pin = Pin(name: "Battle.net", path: "Battle.net Launcher.exe", environment: ["WINE_LARGE_ADDRESS_AWARE": "1"])
        let recipe = Recipe(id: "diablo-iv", kind: .game, title: "Diablo IV",
                            steps: [.environment(name: "HB_FIBER_MIRROR", value: "0")])
        func launch(_ game: String, renderer: Renderer? = nil) -> Pin {
            BattleNetLibrary.clientPin(pin, for: game, settings: settings, recipe: recipe, renderer: renderer)
        }
        XCTAssertEqual(launch("diablo-iv").environment, pin.environment, "Opening the client cannot install a recipe")
        settings.recipes = ["diablo-iv"]
        settings.gameRenderers[recipe.id] = .d3dmetal
        XCTAssertEqual(launch("diablo-iv").environment, ["HB_FIBER_MIRROR": "0", "WINE_LARGE_ADDRESS_AWARE": "1"])
        XCTAssertEqual(launch("diablo-iv").renderer, .d3dmetal)
        XCTAssertEqual(launch("diablo-iv", renderer: .dxmt).renderer, .dxmt)
        XCTAssertTrue(settings.gameEnvironment.isEmpty)
        XCTAssertEqual(launch("overwatch").environment, pin.environment)
        settings.setLocalRevision("reviewed", for: recipe.id)
        XCTAssertEqual(launch("diablo-iv").environment, pin.environment)
    }

    func testWarmClientMustCarryTheGameRecipeBeforePlayCanBeForwarded() throws {
        XCTAssertTrue(BattleNetPlay.isAgent(#"C:\ProgramData\Battle.net\Agent\Agent.9922\Agent.exe"#))
        XCTAssertTrue(BattleNetPlay.isAgent("/b/drive_c/ProgramData/Battle.net/Agent/Agent.exe"))
        XCTAssertFalse(BattleNetPlay.isAgent(#"C:\Other\Agent.exe"#))
        XCTAssertFalse(BattleNetPlay.isAgent(#"C:\ProgramData\Battle.net\Agent\OtherAgent.exe"#))
        var settings = try bottle().settings
        settings.gameEnvironment["diablo-iv"] = ["HB_FIBER_MIRROR": "0"]
        let game = ["HB_FIBER_MIRROR": "0", "WINE_SIMULATE_WRITECOPY": "1"]
        XCTAssertTrue(BattleNetPlay.needsRestart(live: [:], wanted: game, settings: settings))
        XCTAssertTrue(BattleNetPlay.needsRestart(live: ["HB_FIBER_MIRROR": "1"], wanted: game, settings: settings))
        XCTAssertFalse(BattleNetPlay.needsRestart(live: game, wanted: game, settings: settings))
        XCTAssertTrue(BattleNetPlay.needsRestart(live: game, wanted: [:], settings: settings),
                      "Another game must not inherit Diablo’s settings")
        XCTAssertFalse(BattleNetPlay.needsRestart(live: ["PATH": "different"], wanted: [:], settings: settings))
    }

    func testWarmClientMustMatchRendererAndLauncherFlagsEvenBeforeAnyGameRecipe() throws {
        let b = try bottle()
        let flags = BattleNetLibrary.launchEnvironment(in: b, extra: [:])
        let wanted = flags.merging(["WINEDLLPATH_PREPEND": "/d3dmetal/wine"]) { _, value in value }
        func needsRestart(_ live: [String: String]) -> Bool {
            BattleNetPlay.needsRestart(live: live, wanted: wanted, settings: b.settings)
        }
        XCTAssertFalse(needsRestart(wanted))
        XCTAssertTrue(needsRestart(flags), "A WineD3D client started at logon lacks the renderer overlay")
        for (key, value) in ["WINEDLLPATH_PREPEND": "/dxmt/wine", "GRAPHICS_BACKEND": "dxmt",
                             "WINE_SIMULATE_WRITECOPY": "0", "WINE_LARGE_ADDRESS_AWARE": "0"] {
            var live = wanted
            live[key] = value
            XCTAssertTrue(needsRestart(live), key)
        }
        XCTAssertFalse(needsRestart(wanted.merging(["PATH": "/unrelated"]) { _, value in value }))
    }

    func testPlayReadsOnlyTheCurrentClientAndWaitsForBothUpdateSignals() throws {
        let b = try bottle()
        try folder("Games/Diablo IV", in: b)
        let path = "C:/Games/Diablo IV"
        let install = record(uid: "fenris", code: "fenris", path: path)
        try write(clientRecords + install, to: b)
        let game = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        let logs = try folder("users/crossover/AppData/Local/Battle.net/Logs", in: b)
        let log = logs.appending(path: "battle.net-002.log")
        let server = "Opening IPC shared memory. queueName=User:sample:Battle.net IPC ShMem mode=server\r\n"
        let ready = server + "[GameController] {Main} GameController initialization complete\r\n"
        let now = Date()
        let since = now.addingTimeInterval(-5)
        func status() -> BattleNetPlay.Status { BattleNetPlay.status(for: game, in: b, since: since, now: now) }
        XCTAssertEqual(status(), .starting)
        XCTAssertEqual(BattleNetPlay.status(for: game, in: b, since: since, now: now.addingTimeInterval(30)),
                       .ready, "A client with logging disabled still has a path to Play")
        try Data(ready.utf8).write(to: logs.appending(path: "battle.net-001.log"))
        try Data(server.utf8).write(to: log)
        try Data("IPC ShMem mode=client".utf8).write(to: logs.appending(path: "battle.net-003.log"))
        XCTAssertEqual(status(), .starting, "The sign-in window is open despite a playable cached install")
        try Data(ready.utf8).write(to: log)
        XCTAssertEqual(status(), .ready)
        XCTAssertEqual(BattleNetPlay.status(for: game, in: b, since: now.addingTimeInterval(10),
                                           now: now.addingTimeInterval(12)), .starting, "Ignore a previous client's logs")
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: path, playable: false), to: b)
        XCTAssertEqual(status(), .updating)
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: path, updateComplete: false), to: b)
        XCTAssertEqual(status(), .updating, "Playable can be restored while the update is still running")
        try write(clientRecords + install, to: b)
        let updating = ready + "Update started: fenris\r\nUpdate completed: fenris_ptr\r\n"
        try Data(updating.utf8).write(to: log)
        XCTAssertEqual(status(), .updating)
        let done = updating + "Update completed: fenris\r\n"
        try Data(done.utf8).write(to: log)
        XCTAssertEqual(status(), .ready)
        try Data((done + "LaunchBinary: uid=fenris selectedRegion=GLOBAL binaryType=game\r\n").utf8).write(to: log)
        XCTAssertEqual(status(), .launching)
        let large = ready + String(repeating: "x", count: 1_200_000) + "\nUpdate started: fenris\n"
        try Data(large.utf8).write(to: log)
        XCTAssertEqual(status(), .updating, "Check the tail of a long-running client's log")
        let closed = large + "Update completed: fenris\nLaunchBinary: uid=fenris selectedRegion=GLOBAL\n"
            + "InstallState (fenris): gameRunning=0 isGameProcessRunning=0 GameLaunching=0\n"
        try Data(closed.utf8).write(to: log)
        XCTAssertEqual(status(), .ready, "A previous session in the same client ended")
        try write([0x0A, 0x7F], to: b)
        XCTAssertEqual(status(), .updating, "Never forward a command during a partial Agent write")
    }

    func testTheRunningGameIsItsFolderButNotItsLauncher() throws {
        let b = try bottle()
        try folder("Program Files (x86)/Overwatch", in: b, files: ["Overwatch Launcher.exe"])
        try write(clientRecords + record(uid: "prometheus", code: "pro", path: "C:/Program Files (x86)/Overwatch"), to: b)
        let game = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        let marks = BattleNetLibrary.sessionMarkers(for: game)
        XCTAssertEqual(marks.markers.first, "\\Program Files (x86)\\Overwatch\\")
        XCTAssertEqual(marks.excluding, ["Overwatch Launcher.exe"])
        let launcherOnly = """
            4242 ??  S  0:00.10 C:\\Program Files (x86)\\Overwatch\\Overwatch Launcher.exe --productcode=pro
            4243 ??  S  0:03.00 C:\\Program Files (x86)\\Battle.net\\Battle.net.exe
            """
        XCTAssertFalse(SessionWatch.isAlive(markers: marks.markers, excluding: marks.excluding, ps: launcherOnly))
        let playing = launcherOnly + "\n4250 ??  R  1:00.00 C:\\Program Files (x86)\\Overwatch\\_retail_\\Overwatch.exe -uid prometheus"
        XCTAssertTrue(SessionWatch.isAlive(markers: marks.markers, excluding: marks.excluding, ps: playing))
        let session = GameSession(title: game.title, bottleName: "Games", appid: nil, markers: marks.markers, excluding: marks.excluding)
        XCTAssertTrue(SessionWatch.isAlive(session, ps: playing))
        XCTAssertFalse(SessionWatch.isAlive(session, ps: launcherOnly))
        XCTAssertTrue(SessionWatch.isAlive(markers: ["x"], excluding: [], ps: "a x b"), "nothing to leave out is the plain check")
    }

    // MARK: The library

    func testAttentionActionCanFindTheEnvironmentsRelocatedBattleNetClient() throws {
        let b = try bottle("Imported")
        let root = try folder("Games/Battle.net", in: b)
        let client = root.appending(path: "Battle.net.exe")
        try write(record(uid: "battle.net", code: "bna", path: "C:/Games/Battle.net"), to: b)
        try Data().write(to: client)
        XCTAssertNil(GameLauncher.battleNet.installedPin(in: b))
        try SyntheticPE.make(exportName: "Battle.net.exe").write(to: client)
        XCTAssertNil(GameLauncher.battleNet.installedPin(in: b, insideDriveOnly: true))
        let pin = try XCTUnwrap(GameLauncher.battleNet.installedPin(in: b))
        XCTAssertEqual(pin.path, "Games/Battle.net/Battle.net.exe")
        XCTAssertEqual(pin.environment["WINE_SIMULATE_WRITECOPY"], "1")
        XCTAssertNil(GameLauncher.battleNet.installedPin(in: try bottle("Other")))
    }

    func testImportedDiabloMatchesTheBundledRecipeAndKeepsItsSettingsScoped() async throws {
        let b = try bottle("Imported")
        try folder("Games/Diablo IV", in: b, files: ["Diablo IV.exe", "Diablo IV Launcher.exe"])
        try write(clientRecords + record(uid: "fenris", code: "fenris", path: "C:/Games/Diablo IV"), to: b)
        let items = LibraryIndex.build(bottles: [b], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
                                       battleNetByBottle: [b.name: BattleNetLibrary.games(in: b)])
        let item = try XCTUnwrap(items.first { $0.id == "battlenet:fenris" })
        let row = try XCTUnwrap(GameDB(directories: GameDB.defaultDirectories()).entry(for: item))
        let catalog = try BundledData.shared
        let recipe = try XCTUnwrap(catalog.recipes[row.id])
        XCTAssertEqual(recipe.id, "diablo-iv")
        XCTAssertEqual(recipe.requires, ["battle-net"])
        XCTAssertTrue(b.settings.recipes.isEmpty)

        let engine = InstalledEngine(manifest: catalog.defaultEngine, root: tmp)
        var runner = RecipeRunner(paths: PeatPaths(home: tmp), engine: engine, bottle: b)
        _ = try await runner.apply(recipe, resolve: { catalog.recipes[$0] })
        let saved = try Bottle.load(b.url).settings
        XCTAssertEqual(saved.recipes, [recipe.id])
        XCTAssertEqual(saved.renderer, b.settings.renderer)
        XCTAssertEqual(saved.environment, b.settings.environment)

        let client = try XCTUnwrap(GameLauncher.battleNet.recipePin)
        let launch = BattleNetLibrary.clientPin(client, for: row.id, settings: saved, recipe: recipe, renderer: nil)
        XCTAssertEqual(launch.renderer, .d3dmetal)
        XCTAssertEqual(launch.environment["HB_FIBER_MIRROR"], "0")
        XCTAssertEqual(launch.environment["ROSETTA_ADVERTISE_AVX"], "1")
        XCTAssertEqual(launch.environment["WINE_SIMULATE_WRITECOPY"], "1")
        XCTAssertEqual(launch.environment["WINE_LARGE_ADDRESS_AWARE"], "1")
        XCTAssertNil(client.environment["HB_FIBER_MIRROR"])
        XCTAssertTrue(saved.environment(forGame: "overwatch").isEmpty)
    }

    func testInstalledDiabloRemainsVisibleUntilTheAgentRestoresPlay() throws {
        let b = try bottle("Diablo IV")
        let path = "Program Files (x86)/Diablo IV"
        try folder(path, in: b, files: ["Diablo IV Launcher.exe", "Diablo IV.exe"])
        func read(_ playable: Bool) throws -> PeatKit.LibraryItem {
            try write(clientRecords + record(uid: "fenris", code: "fenris", path: "C:/" + path, playable: playable), to: b)
            let items = LibraryIndex.build(bottles: [b], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
                                           battleNetByBottle: [b.name: BattleNetLibrary.games(in: b)])
            return try XCTUnwrap(LibraryIndex.installedForHome(items).first)
        }

        let pending = try read(false)
        XCTAssertEqual(pending.id, "battlenet:fenris")
        XCTAssertTrue(pending.installed)
        XCTAssertFalse(pending.readyOnWindows)
        XCTAssertFalse(pending.needsSteamUpdate)
        XCTAssertEqual(pending.installationIssue, .battleNetAttention)
        let entry = LibraryListing.entry(pending, title: pending.title)
        XCTAssertTrue(entry.installedOnWindows)
        XCTAssertNil(entry.needsSteamUpdate)
        XCTAssertEqual(entry.needsBattleNetAttention, true)
        XCTAssertTrue(LibraryListing.line(entry).hasSuffix("\tinstalled (needs attention)"))

        let ready = try read(true)
        XCTAssertEqual(ready.installationID, pending.installationID)
        XCTAssertNotEqual(ready, pending)
        XCTAssertTrue(ready.readyOnWindows)
        XCTAssertNil(ready.installationIssue)
        let refreshed = LibraryListing.entry(ready, title: ready.title)
        XCTAssertNil(refreshed.needsBattleNetAttention)
        XCTAssertTrue(LibraryListing.line(refreshed).hasSuffix("\tinstalled"))
        let game = try XCTUnwrap(BattleNetLibrary.games(in: b).first)
        XCTAssertEqual(BattleNetLibrary.launch(game, client: nil)?.arguments, ["--productcode=fenris"])
    }

    func testBattleNetReadinessFollowsTheChosenInstallation() throws {
        let a = try bottle("Games"), b = try bottle("Other")
        let path = "Program Files (x86)/Diablo IV"
        for copy in [a, b] {
            try folder(path, in: copy)
            try write(clientRecords + record(uid: "fenris", code: "fenris", path: "C:/" + path, playable: copy.name == b.name), to: copy)
        }
        let games = [a.name: BattleNetLibrary.games(in: a), b.name: BattleNetLibrary.games(in: b)]
        let item = try XCTUnwrap(LibraryIndex.build(bottles: [a, b], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
                                                  battleNetByBottle: games, defaultBottle: a.name).first)
        XCTAssertEqual(item.bottleName, b.name)
        XCTAssertEqual(item.installations.filter(\.readyOnWindows).map(\.bottleName), [b.name])
        XCTAssertEqual(item.installations.filter { $0.installationIssue == .battleNetAttention }.map(\.bottleName), [a.name])
        let pending = item.homed(in: a.name)
        XCTAssertEqual(pending.installationIssue, .battleNetAttention)
        XCTAssertTrue(pending.homed(in: b.name).readyOnWindows)
    }

    func testOneTilePerGameHomedLikeSteams() {
        func bottle(_ name: String) -> Bottle {
            Bottle(url: URL(fileURLWithPath: "/tmp/hb-lib-tests/bottles/\(name)"), settings: BottleSettings(name: name, engineID: "e"))
        }
        func game(in name: String, played: Date? = nil) -> BattleNetGame {
            BattleNetGame(productCode: "pro", uid: "prometheus", title: "Overwatch", installPath: "C:/Program Files (x86)/Overwatch",
                          folder: URL(fileURLWithPath: "/tmp/hb-lib-tests/bottles/\(name)/drive_c/Program Files (x86)/Overwatch"),
                          launcher: nil, sizeOnDisk: 7, lastPlayed: played,
                          boxArt: URL(string: "https://bnetxboxassets.akamaized.net/pro/box-enUS.webp"))
        }
        let a = bottle("a"), games = bottle("Games")
        let both = ["a": [game(in: "a")], "Games": [game(in: "Games", played: Date(timeIntervalSince1970: 100))]]
        var items = LibraryIndex.build(bottles: [a, games], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
                                       battleNetByBottle: both, defaultBottle: "Games")
        XCTAssertEqual(items.count, 1, "one tile per game, never per install")
        let item = items[0]
        XCTAssertEqual(item.id, "battlenet:pro")
        XCTAssertEqual(item.source, .battlenet)
        XCTAssertEqual(item.battleNetProduct, "pro")
        XCTAssertEqual(item.bottleName, "Games", "the default environment before name order")
        XCTAssertEqual(item.otherBottles, ["a"])
        XCTAssertEqual(Set(item.installations.compactMap(\.bottleName)), ["a", "Games"])
        XCTAssertEqual(Set(item.installations.map(\.installationID)).count, 2)
        XCTAssertTrue(item.installed)
        XCTAssertEqual(item.sizeOnDisk, 7)
        XCTAssertEqual(item.lastPlayed, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(item.artworkTall?.host, "bnetxboxassets.akamaized.net")
        XCTAssertEqual(item.homed(in: "a").battleNetProduct, "pro", "Play in another environment keeps the product")
        items = LibraryIndex.build(bottles: [a, games], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
                                   battleNetByBottle: both, plays: ["battlenet:pro": .init(lastPlayedAt: Date(timeIntervalSince1970: 200), bottle: "a")],
                                   defaultBottle: "Games")
        XCTAssertEqual(items[0].bottleName, "a", "where it was last played comes first")
        XCTAssertEqual(items[0].lastPlayed, Date(timeIntervalSince1970: 200))
        XCTAssertEqual(LibraryIndex.installedForHome(items).map(\.id), ["battlenet:pro"], "installed, so on the Home row")
        XCTAssertEqual(Uninstall.route(for: items[0]), .windowsUninstaller, "Battle.net's own uninstaller, through Add or Remove Programs")
    }
}
