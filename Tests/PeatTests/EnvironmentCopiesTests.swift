import XCTest
@testable import PeatKit

/// A game installed in more than one environment (highball#264), and an environment that
/// already fits a game's engine (highball-db#318).
final class EnvironmentCopiesTests: XCTestCase {
    private func bottle(_ name: String) -> Bottle {
        Bottle(url: URL(fileURLWithPath: "/tmp/hb-copies-tests/bottles/\(name)"),
               settings: BottleSettings(name: name, engineID: "e"))
    }
    private func steam(_ appid: Int, _ name: String, ready: Bool = true, size: Int64 = 10) -> SteamGame {
        SteamGame(appid: appid, name: name, installdir: name, sizeOnDisk: size, stateFlags: ready ? 4 : 2, lastPlayed: nil)
    }

    // MARK: Where a shared game lives

    func testOverviewUsesEachInstalledSteamCopyAndItsOwnStatus() throws {
        let updating = SteamGame(appid: 42, name: "Puzzle", installdir: "Puzzle", sizeOnDisk: 20,
                                 stateFlags: 6, lastPlayed: Date(timeIntervalSince1970: 10))
        let rows = LibraryIndex.build(
            bottles: [bottle("Other"), bottle("Games"), bottle("Partial")],
            steamByBottle: ["Other": [updating], "Games": [steam(42, "Puzzle", size: 30)],
                            "Partial": [steam(42, "Puzzle", ready: false)]],
            macInstalled: [steam(42, "Puzzle", size: 40)], epicOwned: [], epicInstalls: [:],
            plays: ["steam:42": .init(lastPlayedAt: Date(timeIntervalSince1970: 20), bottle: "Games")]
        ).flatMap(\.installations)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(Set(rows.map(\.installationID)).count, 3)
        XCTAssertEqual(Set(rows.map(\.id)), ["steam:42"])
        XCTAssertEqual(rows.filter(\.installedOnMac).map(\.sizeOnDisk), [40])
        XCTAssertEqual(rows.filter(\.readyOnWindows).map(\.bottleName), ["Games"])
        XCTAssertEqual(rows.filter(\.needsSteamUpdate).map(\.bottleName), ["Other"])
        XCTAssertTrue(rows.filter(\.installed).allSatisfy { !$0.installedOnMac && $0.hasSeparateMacCopy })
        XCTAssertEqual(LibraryIndex.installedForHome(rows).map(\.sizeOnDisk), [30, 20, 40])
    }

    func testOverviewKeepsEveryGOGInstallationAndOnlyOneOwnedRecord() {
        let game = GOGStore.InstalledGame(id: "3", title: "Game", folder: bottle("Games").driveC,
                                          buildID: nil, clientID: nil, dlcIDs: [], tasks: [])
        let rows = LibraryIndex.build(
            bottles: [bottle("Games"), bottle("Test")], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
            gogGames: [.init(id: "7", title: "Owned")],
            gogInstalledByBottle: ["Test": [game], "Games": [game]], gogMacInstalled: ["3"]
        ).flatMap(\.installations)
        XCTAssertEqual(rows.filter(\.installed).compactMap(\.bottleName), ["Games", "Test"])
        XCTAssertEqual(rows.filter(\.installedOnMac).map(\.id), ["gog:3"])
        XCTAssertEqual(rows.filter { !$0.installedAnywhere }.map(\.id), ["gog:7"])
    }

    func testAmbiguityRequiresAChoiceAndMissingChoiceNeverFallsBack() {
        XCTAssertNil(EnvironmentDestination.resolved([]))
        XCTAssertNil(EnvironmentDestination.resolved(["Games", "Other"]))
        XCTAssertNil(EnvironmentDestination.resolved(["Games"], explicit: "Removed"))
        XCTAssertEqual(EnvironmentDestination.resolved(["Games"]), "Games")
        XCTAssertEqual(EnvironmentDestination.resolved(["Games", "Other"], explicit: "Other"), "Other")
    }

    func testLauncherPickerShowsOnlyInstalledClientsAndOpensOnlyUnambiguousCopies() {
        let groups = LauncherGroup.installed(environments: ["Games", "Racing", "Work"], steamForMac: false) {
            client, name in
            (client == .steam && name != "Work") || (client == .battleNet && name == "Games")
        }
        XCTAssertEqual(groups.map(\.client), [.steam, .battleNet])
        XCTAssertEqual(groups.first?.copies, [.windows(.steam, "Games"), .windows(.steam, "Racing")])
        XCTAssertNil(groups.first?.onlyCopy)
        XCTAssertEqual(groups.last?.onlyCopy, .windows(.battleNet, "Games"))
    }

    func testLauncherPickerDistinguishesSteamForMacFromAWindowsCopyNamedMac() {
        let both = LauncherGroup.installed(environments: ["Mac"], steamForMac: true) { client, _ in client == .steam }
        XCTAssertEqual(both.count, 1)
        XCTAssertEqual(both.first?.copies, [.windows(.steam, "Mac"), .steamForMac])
        XCTAssertNil(both.first?.onlyCopy)
        let native = LauncherGroup.installed(environments: [], steamForMac: true) { _, _ in false }
        XCTAssertEqual(native.first?.onlyCopy, .steamForMac)
        let none = LauncherGroup.installed(environments: ["Games"], steamForMac: false) { _, _ in false }
        XCTAssertTrue(none.isEmpty)
    }

    func testClientNavigationShowsTheGameWithoutPlayingIt() {
        XCTAssertEqual(SteamLibrary.clientURL(for: 123).absoluteString, "steam://nav/games/details/123")
        XCTAssertEqual(SteamLibrary.clientURL(for: nil).absoluteString, "steam://open/main")
        XCTAssertEqual(SteamLibrary.clientURL(for: 0).absoluteString, "steam://open/main")
    }

    func testImportedLauncherMustExistInTheRequestedEnvironment() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var target = Bottle(url: root, settings: BottleSettings(name: "Other", engineID: "wine"))
        let pin = Pin(name: "Steam", path: "Program Files (x86)/Steam/steam.exe", arguments: ["-silent"])
        let client = pin.executableURL(driveC: target.driveC)
        try FileManager.default.createDirectory(at: client.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: client)
        XCTAssertNil(GameLauncher.steam.installedPin(in: target))
        try SyntheticPE.make(exportName: "steam.exe").write(to: client)
        XCTAssertEqual(GameLauncher.steam.installedPin(in: target)?.path, pin.path)
        XCTAssertNil(GameLauncher.steam.installedPin(in: bottle("Games")))
        target.settings.pins = [pin]
        XCTAssertEqual(GameLauncher.steam.installedPin(in: target)?.arguments, ["-silent"])
    }

    func testEpicLauncherIsOptionalAndDetectedPerEnvironment() throws {
        let recipe = try XCTUnwrap(BundledData.shared.recipes[GameLauncher.epic.id])
        XCTAssertNil(recipe.blocked)
        XCTAssertNil(recipe.renderer, "Installing a client must preserve the environment's renderer")
        XCTAssertTrue(recipe.steps.contains {
            if case let .installer(url, _, _, _, _, _) = $0 { return url.pathExtension == "msi" }
            return false
        })
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = Bottle(url: root, settings: BottleSettings(name: "Epic", engineID: "wine"))
        let client = target.driveC.appending(path: "Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
        XCTAssertNil(GameLauncher.epic.installedPin(in: target))
        try FileManager.default.createDirectory(at: client.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SyntheticPE.make(exportName: "EpicGamesLauncher.exe").write(to: client)
        let launcher = try XCTUnwrap(GameLauncher.epic.installedPin(in: target))
        XCTAssertEqual(launcher.renderer, .dxvk)
        XCTAssertNil(GameLauncher.epic.installedPin(in: bottle("Games")))
    }

    func testTheDefaultEnvironmentHoldsASharedGameBeforeOneSortedEarlierByName() {
        let clean = bottle("Clean"), games = bottle("Games")
        let both = ["Clean": [steam(1, "Streets of Rage 4")], "Games": [steam(1, "Streets of Rage 4")]]
        let byName = LibraryIndex.build(bottles: [clean, games], steamByBottle: both, epicOwned: [], epicInstalls: [:])
        XCTAssertEqual(byName.first?.bottleName, "Clean", "without a default, the name decides, as before")
        let items = LibraryIndex.build(bottles: [clean, games], steamByBottle: both, epicOwned: [], epicInstalls: [:],
                                       defaultBottle: "Games")
        XCTAssertEqual(items.first?.bottleName, "Games")
        XCTAssertEqual(items.first?.otherBottles, ["Clean"])
    }

    func testOwnedGamesNotInstalledAnywhereGoToTheDefaultEnvironment() {
        let clean = bottle("Clean"), games = bottle("Games")
        let owned = [OwnedSteamGame(appid: 9, name: "Hades")]
        let items = LibraryIndex.build(bottles: [clean, games], steamByBottle: [:],
                                       steamOwnedByBottle: ["Clean": owned, "Games": owned],
                                       epicOwned: [], epicInstalls: [:], defaultBottle: "Games")
        XCTAssertEqual(items.first { $0.id == "steam:9" }?.bottleName, "Games")
    }

    func testThePlayedEnvironmentStillWinsOverTheDefault() {
        let clean = bottle("Clean"), games = bottle("Games")
        let both = ["Clean": [steam(1, "Bloody Spell")], "Games": [steam(1, "Bloody Spell")]]
        let items = LibraryIndex.build(bottles: [clean, games], steamByBottle: both, epicOwned: [], epicInstalls: [:],
                                       plays: ["steam:1": .init(lastPlayedAt: Date(), bottle: "Clean")],
                                       defaultBottle: "Games")
        XCTAssertEqual(items.first?.bottleName, "Clean", "a game played from a second environment stays there")
    }

    // MARK: Counting what an environment holds

    func testAnEnvironmentCountsEveryGameInstalledInItNotJustTheTilesHomedThere() {
        let clean = bottle("Clean"), games = bottle("Games")
        let steamByBottle = ["Clean": [steam(1, "A"), steam(2, "B")],
                             "Games": [steam(1, "A"), steam(2, "B"), steam(3, "C", ready: false)]]
        let items = LibraryIndex.build(bottles: [clean, games], steamByBottle: steamByBottle,
                                       steamOwnedByBottle: ["Clean": (10..<130).map { OwnedSteamGame(appid: $0, name: "Owned \($0)") }],
                                       epicOwned: [], epicInstalls: [:])
        // Before: Clean showed 120 titles (owned, not installed) and Games almost none.
        let c = LibraryIndex.footprint(of: "Clean", items: items, steamGames: steamByBottle["Clean"]!)
        let g = LibraryIndex.footprint(of: "Games", items: items, steamGames: steamByBottle["Games"]!)
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(g.count, 2, "a half-downloaded game is not installed yet")
        XCTAssertEqual(c.bytes, 20)
    }

    func testProgramsCountInTheirOwnEnvironment() {
        var a = bottle("a")
        a.settings.pins = [Pin(name: "MyGame", path: "Games/my.exe")]
        let items = LibraryIndex.build(bottles: [a], steamByBottle: [:], epicOwned: [], epicInstalls: [:])
        XCTAssertEqual(LibraryIndex.footprint(of: "a", items: items, steamGames: []).count, 1)
        XCTAssertEqual(LibraryIndex.footprint(of: "b", items: items, steamGames: []).count, 0)
    }

    // MARK: A copy seen from another environment

    func testAGameHomedInAnotherEnvironmentThatHoldsACopyIsInstalledThere() {
        let item = LibraryItem(source: .steam, id: "steam:1", title: "A", bottleName: "Games", installed: true,
                               steamAppID: 1, otherBottles: ["Clean", "W11"], sizeOnDisk: 5)
        let there = item.homed(in: "W11")
        XCTAssertEqual(there.bottleName, "W11")
        XCTAssertTrue(there.installed)
        XCTAssertEqual(there.otherBottles, ["Clean", "Games"])
        XCTAssertEqual(there.id, item.id, "the same game, so plays and covers follow it")
        let notThere = item.homed(in: "Fresh")
        XCTAssertFalse(notThere.installed, "Install hands it to that environment's Steam")
        XCTAssertEqual(notThere.otherBottles, ["Clean", "Games", "W11"])
        XCTAssertEqual(item.homed(in: "Games"), item)
    }

    // MARK: An environment that already fits

    func testTheEnvironmentHoldingTheGameComesFirstThenTheOneWithTheFix() {
        let any = EnvironmentFit.Candidate(name: "Overwatch 2", holdsGame: false, hasFix: false)
        let fix = EnvironmentFit.Candidate(name: "Mirror's Edge Catalyst", holdsGame: false, hasFix: true)
        let game = EnvironmentFit.Candidate(name: "W11", holdsGame: true, hasFix: false)
        XCTAssertEqual(EnvironmentFit.best([any, fix, game])?.name, "W11")
        XCTAssertEqual(EnvironmentFit.best([any, fix])?.name, "Mirror's Edge Catalyst")
        XCTAssertEqual(EnvironmentFit.best([any])?.name, "Overwatch 2")
        XCTAssertNil(EnvironmentFit.best([]))
        let first = EnvironmentFit.Candidate(name: "A", holdsGame: false, hasFix: true)
        XCTAssertEqual(EnvironmentFit.best([first, fix])?.name, "A", "ties keep the app's order")
    }

    // MARK: A program whose file is gone

    func testAProgramWhoseFileIsGoneIsNotInstalled() {
        var games = bottle("Games")
        let here = Pin(name: "Here", path: "Games/here.exe")
        let gone = Pin(name: "GTA V", path: "/Volumes/MEDIA_DEV/roms/windows/Grand Theft Auto V.pc/PlayGTAV.exe")
        games.settings.pins = [here, gone]
        let items = LibraryIndex.build(bottles: [games], steamByBottle: [:], epicOwned: [], epicInstalls: [:],
                                       pinExists: { _, pin in pin.id == here.id })
        XCTAssertEqual(items.first { $0.pinID == here.id }?.installed, true)
        XCTAssertEqual(items.first { $0.pinID == gone.id }?.installed, false, "the Installed filter hides it (highball#269)")
        let unchecked = LibraryIndex.build(bottles: [games], steamByBottle: [:], epicOwned: [], epicInstalls: [:])
        XCTAssertTrue(unchecked.filter { $0.source == .pin }.allSatisfy(\.installed), "without a check every program counts, as before")
    }
}
