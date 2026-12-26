import XCTest
@testable import PeatKit

final class EngineUpdateTests: XCTestCase {
    private let fm = FileManager.default
    private let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    private var bottles: BottleStore { BottleStore(paths: paths) }
    private var renderers: RendererStore { RendererStore(paths: paths) }

    override func tearDownWithError() throws {
        if fm.fileExists(atPath: paths.home.path) { try fm.removeItem(at: paths.home) }
    }

    private func stage(_ ids: String...) throws {
        for id in ids {
            let package = try XCTUnwrap(BundledData.shared.rendererPackages.first { $0.id == id })
            try fm.createDirectory(at: renderers.directory(package).appending(path: "\(package.mode.rawValue)/wine"),
                                   withIntermediateDirectories: true)
        }
    }

    private func fixture(_ name: String, pin: Bool = false, id: String? = nil) throws -> InstalledEngine {
        let catalog = try BundledData.shared
        let manifest = try XCTUnwrap(catalog.engines.first { $0.id == (id ?? catalog.defaultEngine.id) })
        let root = paths.engine(manifest.id)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try manifest.save(to: root.appending(path: "manifest.json"))
        var settings = BottleSettings(name: name, engineID: manifest.id)
        settings.engineVersionPinned = pin
        let bottle = Bottle(url: paths.bottle(name), settings: settings)
        try fm.createDirectory(at: bottle.url, withIntermediateDirectories: true)
        try bottle.save()
        return InstalledEngine(manifest: manifest, root: root)
    }

    func testPinAndUnpinAnyRevisionWithoutChangingTheAssignmentOrUserChoices() throws {
        let catalog = try BundledData.shared
        for id in [catalog.defaultEngine.id, "x64-crossover26.3-r39", "arm64-wine11.18-r7", "x64-metalsharp17.0-r1"] {
            let engine = try fixture(id, id: id)
            let before = try Data(contentsOf: engine.root.appending(path: "manifest.json"))
            var bottle = try bottles.get(id)
            bottle.settings.rendererPackages["dxmt"] = "chosen-by-user"
            try bottle.save()
            for pinned in [true, false] {
                try bottles.setEngineVersionPinned(pinned, for: id, engineID: id)
                let saved = try Bottle.load(bottle.url)
                XCTAssertEqual(saved.settings.engineID, id)
                XCTAssertEqual(saved.settings.engineVersionPinned, pinned)
                XCTAssertEqual(saved.settings.rendererPackages, ["dxmt": "chosen-by-user"])
            }
            XCTAssertThrowsError(try bottles.setEngineVersionPinned(true, for: id, engineID: "different"))
            XCTAssertFalse(try bottles.get(id).settings.engineVersionPinned)
            XCTAssertEqual(try Data(contentsOf: engine.root.appending(path: "manifest.json")), before)
        }
        XCTAssertFalse(fm.fileExists(atPath: paths.downloads.path))
    }

    func testPrePinSettingsAndCustomWineMigrateWithoutReplacingUserData() throws {
        let catalog = try BundledData.shared
        let previous = "dxmt-a444716"
        try stage(previous)
        var imported = catalog.defaultEngine
        imported.id = "custom-wine-r12"
        imported.importedFromSettings = true
        let root = paths.engine(imported.id)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try imported.save(to: root.appending(path: "manifest.json"))
        let folder = paths.bottle("Custom")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = folder.appending(path: "bottle.json")
        let legacy = #"{"formatVersion":3,"name":"Custom","engineID":"custom-wine-r12","futureSetting":"kept","rendererPackages":{"dxmt":"my-build"}}"#
        try Data(legacy.utf8).write(to: settings)
        let bottle = try XCTUnwrap(bottles.list().first)
        XCTAssertFalse(bottle.settings.engineVersionPinned)
        XCTAssertEqual(bottle.settings.resolvedRendererPackages?["dxmt"], previous)
        XCTAssertEqual(bottle.rendererPackages["dxmt"], "my-build")
        try bottles.setEngineVersionPinned(true, for: bottle.name, engineID: imported.id)
        let pinned = try Bottle.load(folder)
        XCTAssertTrue(pinned.settings.engineVersionPinned)
        XCTAssertEqual(pinned.settings.engineID, imported.id)
        XCTAssertEqual(pinned.settings.rendererPackages["dxmt"], "my-build")
        let data = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]
        XCTAssertEqual(data?["futureSetting"] as? String, "kept")
    }

    func testPreviousPinsAndAutomaticSelectionsStayPutAcrossSharedDownloads() async throws {
        let previous = "dxmt-a444716", current = "dxmt-331c552"
        let oldMetal = "d3dmetal-4.0b3", newMetal = "d3dmetal-4.0b4"
        try stage(previous, oldMetal)
        let engine = try fixture("Games", pin: true)
        _ = try fixture("Work")
        let legacy = try Bottle.load(paths.bottle("Games"))
        XCTAssertNil(legacy.settings.resolvedRendererPackages)
        _ = try bottles.list()
        let existing = try Bottle.load(legacy.url)
        XCTAssertTrue(existing.settings.engineVersionPinned)
        XCTAssertEqual(existing.rendererPackages, ["dxmt": previous, "d3dmetal": oldMetal])
        XCTAssertTrue(existing.settings.rendererPackages.isEmpty)
        let packages = try renderers.availablePackages()
        let before = try Data(contentsOf: existing.settingsURL)
        try stage(current, newMetal)
        let installed: Set<String> = [previous, current, oldMetal, newMetal]
        let migrated = try bottles.list()
        XCTAssertEqual(try Data(contentsOf: existing.settingsURL), before)
        for bottle in migrated {
            let launch = engine.selecting(bottle.rendererPackages)
            XCTAssertEqual(launch.selectedPackage(for: .dxmt)?.id, previous)
            XCTAssertEqual(launch.selectedPackage(for: .d3dmetal)?.id, oldMetal)
        }
        XCTAssertTrue(engine.proposedRendererUpdates(for: existing.settings, in: packages, installed: installed).isEmpty)
        try bottles.setEngineVersionPinned(false, for: "Games", engineID: engine.id)
        let unpinned = try bottles.get("Games")
        XCTAssertEqual(unpinned.rendererPackages, existing.rendererPackages)
        let proposed = engine.proposedRendererUpdates(for: unpinned.settings, in: packages, installed: installed)
        XCTAssertEqual(Set(proposed.map(\.id)), [current, newMetal])
        try await bottles.applyRendererUpdates(proposed, to: unpinned)
        let accepted = try bottles.get("Games")
        XCTAssertEqual(accepted.rendererPackages, ["dxmt": current, "d3dmetal": newMetal])
        XCTAssertEqual(accepted.settings.engineID, engine.id)
        XCTAssertTrue(accepted.settings.rendererPackages.isEmpty)
        XCTAssertTrue(engine.proposedRendererUpdates(for: accepted.settings, in: packages, installed: installed).isEmpty)
        XCTAssertEqual(try bottles.get("Work").rendererPackages, existing.rendererPackages)
        XCTAssertFalse(fm.fileExists(atPath: paths.downloads.path))
    }

    func testPinWhileReviewingPreventsAStaleUpdateAndProtectsHelperVersions() async throws {
        let previous = "dxmt-a444716", current = "dxmt-331c552"
        try stage(previous)
        let engine = try fixture("Games")
        var bottle = try bottles.get("Games")
        bottle.settings.renderer = .wined3d
        try bottle.save()
        try stage(current)
        let updates = engine.proposedRendererUpdates(for: bottle.settings, in: try renderers.availablePackages(),
                                                    installed: [previous, current])
        XCTAssertEqual(updates.map(\.id), [current])
        try bottles.setEngineVersionPinned(true, for: bottle.name, engineID: engine.id)
        do {
            try await bottles.applyRendererUpdates(updates, to: bottle)
            XCTFail("Pin changed during review")
        } catch PeatError.failed {}
        XCTAssertEqual(try bottles.get("Games").rendererPackages["dxmt"], previous)
        XCTAssertThrowsError(try renderers.remove(previous))
        try bottles.setEngineVersionPinned(false, for: bottle.name, engineID: engine.id)
        var edited = try bottles.get("Games")
        edited.settings.rendererPackages["dxmt"] = previous
        try edited.save()
        do {
            try await bottles.applyRendererUpdates(updates, to: bottle)
            XCTFail("Explicit renderer choice changed during review")
        } catch PeatError.failed {}
        XCTAssertEqual(try bottles.get("Games").settings.rendererPackages["dxmt"], previous)
    }

    func testGameOverrideAndRecommendedUseSeparateChoicesWhenTheEngineIsPinned() throws {
        let previous = "dxmt-a444716", current = "dxmt-331c552"
        try stage(previous)
        let engine = try fixture("Games", pin: true)
        _ = try bottles.list()
        try stage(current)
        var bottle = try bottles.get("Games")
        bottle.settings.rendererPackages["dxmt"] = current
        let library = LibraryStore(paths: paths)
        library.setRendererOverride(.dxmt, for: "steam:1", version: .recommended)
        library.setRendererOverride(.dxmt, for: "steam:2", version: .pinned(current))
        let games = library.rendererPreferences()
        XCTAssertEqual(bottle.applying(games["steam:1"]).rendererPackages["dxmt"], previous)
        XCTAssertEqual(bottle.applying(games["steam:2"]).rendererPackages["dxmt"], current)
        XCTAssertEqual(bottle.rendererPackages["dxmt"], current)
        bottle.settings.selectRendererVersion(.recommended, for: .dxmt, in: engine)
        XCTAssertNil(bottle.settings.rendererPackages["dxmt"])
        XCTAssertEqual(bottle.rendererPackages["dxmt"], current)
        XCTAssertTrue(bottle.settings.engineVersionPinned)
    }

    private func group(_ mode: Renderer, _ engine: InstalledEngine) throws -> RendererVersionGroup {
        let catalog = try renderers.availablePackages()
        let installed = Set(catalog.filter(renderers.installed).map(\.id))
        return try XCTUnwrap(engine.manifest.rendererVersionGroups(in: catalog, installed: installed).first { $0.id == mode })
    }

    private func game(_ id: String, _ mode: Renderer? = .dxmt) -> RendererGame {
        RendererGame(id: id, name: id, mode: mode, legacy: LibraryStore(paths: paths).rendererPreferences()[id])
    }

    func testGameThenEnvironmentUpdateIncludingTwoCopiesAndKeptVersions() async throws {
        let old = "dxmt-a444716", latest = "dxmt-331c552", metal = "d3dmetal-4.0b3"
        try stage(old, metal)
        let engine = try fixture("Games")
        _ = try fixture("Other")
        _ = try bottles.list()
        let before = try bottles.get("Games")
        try stage(latest, "d3dmetal-4.0b4")
        let versions = try group(.dxmt, engine)
        let store = LibraryStore(paths: paths)
        store.setRendererOverride(.dxmt, for: "steam:3", version: .pinned(old))
        let games = [game("steam:1"), game("steam:2"), game("steam:3"), game("steam:4", .d3dmetal), game("steam:5", nil)]
        let change = try XCTUnwrap(RendererChange(in: before, group: versions, games: games,
                                                 game: games[0], action: .update, store: renderers))
        XCTAssertEqual(change.affected.map(\.id), ["steam:1"])
        XCTAssertNil(games[0].graphics(in: change.after).mode, "Automatic must remain Automatic")
        XCTAssertEqual(games[0].graphics(in: change.after).versions["dxmt"], .selected(latest))
        XCTAssertEqual(try bottles.get("Games").rendererPackages["dxmt"], old, "Review must have no side effects")
        try await bottles.applyRendererChange(change)
        let one = try bottles.get("Games")
        XCTAssertEqual(one.settings.engineID, before.settings.engineID)
        XCTAssertEqual(one.rendererPackages["dxmt"], old)
        let launch = one.applying(games[0].graphics(in: one.settings))
        XCTAssertEqual(engine.selecting(launch.rendererPackages).selectedPackage(for: .dxmt)?.id, latest)
        XCTAssertEqual(games[0].package(in: try bottles.get("Other").settings), old)
        XCTAssertNil(RendererChange(in: one, group: versions, games: games, game: games[0], action: .update, store: renderers))
        XCTAssertNil(RendererChange(in: one, group: versions, games: games, game: games[2], action: .update, store: renderers))
        XCTAssertThrowsError(try renderers.remove(latest), "Protect an accepted game-only update")
        let all = try XCTUnwrap(RendererChange(in: one, group: versions, games: games, action: .update, store: renderers))
        XCTAssertEqual(all.affected.map(\.id), ["steam:2"])
        try await bottles.applyRendererChange(all)
        let updated = try bottles.get("Games")
        XCTAssertEqual(updated.settings.engineID, before.settings.engineID)
        XCTAssertEqual(updated.rendererPackages["dxmt"], latest)
        XCTAssertEqual(updated.rendererPackages["d3dmetal"], metal)
        XCTAssertNil(games[0].graphics(in: updated.settings).versions["dxmt"])
        XCTAssertEqual(games[2].package(in: updated.settings), old)
        XCTAssertNil(RendererChange(in: updated, group: versions, games: games, action: .update, store: renderers))
        XCTAssertEqual(try bottles.get("Other").rendererPackages, before.rendererPackages)
    }

    func testCatchUpOneOlderGameWhenDefaultIsCurrentAndKeepIsSeparate() async throws {
        let old = "dxmt-a444716", latest = "dxmt-331c552"
        try stage(old, latest)
        let engine = try fixture("Games")
        let versions = try group(.dxmt, engine)
        let users = [game("steam:1"), game("steam:2")]
        let start = try bottles.get("Games")
        let pick = try XCTUnwrap(RendererChange(in: start, group: versions, games: users, game: users[0],
                                               action: .choose(old), store: renderers))
        try await bottles.applyRendererChange(pick)
        var bottle = try bottles.get("Games")
        XCTAssertEqual(users[0].graphics(in: bottle.settings).versions["dxmt"], .selected(old))
        let update = try XCTUnwrap(RendererChange(in: bottle, group: versions, games: users, action: .update, store: renderers))
        XCTAssertEqual(update.affected, [users[0]])
        bottle.settings.chooseGameVersion(old, for: .dxmt, itemID: users[0].id, legacy: nil, keep: true)
        try bottle.save()
        XCTAssertNil(RendererChange(in: bottle, group: versions, games: users, action: .update, store: renderers))
        do {
            try await bottles.applyRendererChange(update)
            XCTFail("An out-of-date review changed a kept version")
        } catch PeatError.failed {}
        bottle.settings.chooseGameVersion(old, for: .dxmt, itemID: users[0].id, legacy: nil, keep: false)
        XCTAssertEqual(users[0].package(in: bottle.settings), old)
        bottle.settings.keepRenderer(true, for: .dxmt, current: latest)
        XCTAssertNil(RendererChange(in: bottle, group: versions, games: users, game: users[0], action: .update, store: renderers))
        bottle.settings.keepRenderer(false, for: .dxmt, current: latest)
        bottle.settings.engineVersionPinned = true
        XCTAssertNil(RendererChange(in: bottle, group: versions, games: users, action: .update, store: renderers))
        XCTAssertNil(RendererChange(in: bottle, group: versions, games: users, game: users[0], action: .update, store: renderers))
        bottle.settings.engineVersionPinned = false
        try bottle.save()
        let follow = try XCTUnwrap(RendererChange(in: bottle, group: versions, games: users, game: users[0],
                                                   action: .inherit, store: renderers))
        try await bottles.applyRendererChange(follow)
        XCTAssertNil(users[0].graphics(in: try bottles.get("Games").settings).versions["dxmt"])
    }

    func testEngineSetupMatchesReviewAndPreservesExplicitHolds() throws {
        let old = "dxmt-a444716", latest = "dxmt-331c552", metal = "d3dmetal-4.0b3"
        try stage(old, metal)
        let previous = try fixture("Games", id: "x64-crossover26.3-r39")
        let target = try fixture("Other", id: "x64-crossover26.3-r40")
        var settings = try bottles.get("Games").settings
        settings.keepRenderer(true, for: .d3dmetal, current: metal)
        settings.chooseGameVersion(old, for: .dxmt, itemID: "steam:1", legacy: nil, keep: true)
        settings.chooseGameVersion(latest, for: .dxmt, itemID: "steam:2", legacy: nil)
        let plan = try target.rendererSetup(from: settings)
        XCTAssertEqual(plan.after.defaultPackage(for: .dxmt), latest)
        XCTAssertEqual(plan.after.defaultPackage(for: .d3dmetal), metal)
        XCTAssertEqual(game("steam:1").package(in: plan.after), old)
        XCTAssertEqual(game("steam:2").package(in: plan.after), latest)
        XCTAssertNil(game("steam:2").graphics(in: plan.after).versions["dxmt"])
        XCTAssertThrowsError(try settings.selectEngine(target, reviewed: plan), "Required packages are not staged yet")
        XCTAssertEqual(settings.engineID, previous.id)
        for package in plan.packages { try stage(package.id) }
        var changed = settings
        changed.engineVersionPinned = true
        XCTAssertThrowsError(try changed.selectEngine(target, reviewed: plan))
        XCTAssertEqual(changed.engineID, previous.id)
        try settings.selectEngine(target, reviewed: plan)
        XCTAssertEqual(settings.resolvedRendererPackages, plan.after.resolvedRendererPackages)
        XCTAssertEqual(settings.gameGraphics, plan.after.gameGraphics)
        XCTAssertEqual(settings.rendererPackages, plan.after.rendererPackages)
        XCTAssertFalse(settings.engineVersionPinned)
        settings.selectEngine(previous, pinned: false)
        XCTAssertFalse(settings.engineVersionPinned)
        XCTAssertEqual(game("steam:1").package(in: settings), old)
    }

    func testReleasingAnOldEnvironmentHoldDoesNotDowngradeRecommendedGames() async throws {
        let old = "dxmt-a444716", latest = "dxmt-331c552"
        try stage(old, latest)
        let engine = try fixture("Games")
        let library = LibraryStore(paths: paths)
        library.setRendererOverride(.dxmt, for: "steam:1", version: .recommended)
        let legacy = library.rendererPreferences()
        var bottle = try bottles.get("Games")
        bottle.settings.rendererPackages["dxmt"] = old
        XCTAssertEqual(game("steam:1").package(in: bottle.settings), latest)
        bottle.settings.keepRenderer(false, for: .dxmt, current: old, legacy: legacy)
        try bottle.save()
        let current = try bottles.get("Games")
        XCTAssertEqual(game("steam:1").package(in: current.settings), latest)
        XCTAssertEqual(game("steam:2").package(in: current.settings), old)
        let update = try XCTUnwrap(RendererChange(in: current, group: try group(.dxmt, engine),
                                                  games: [game("steam:1"), game("steam:2")], action: .update, store: renderers))
        XCTAssertEqual(update.affected.map(\.id), ["steam:2"])
        try await bottles.applyRendererChange(update)
        XCTAssertEqual(game("steam:2").package(in: try bottles.get("Games").settings), latest)
    }

    func testManualDefaultOnlyChangesFollowersAndKeepsOtherModesInTheSameGame() async throws {
        let old = "dxmt-a444716", latest = "dxmt-331c552", metal = "d3dmetal-4.0b3"
        try stage(old, latest, metal)
        let engine = try fixture("Games")
        let users = [game("steam:1"), game("steam:2")]
        var bottle = try bottles.get("Games")
        bottle.settings.chooseGameVersion(latest, for: .dxmt, itemID: "steam:1", legacy: nil, keep: true)
        bottle.settings.chooseGameVersion(metal, for: .d3dmetal, itemID: "steam:1", legacy: nil, keep: true)
        var graphics = users[0].graphics(in: bottle.settings)
        graphics.mode = .dxmt
        bottle.settings.setGraphics(graphics, for: "steam:1")
        try bottle.save()
        let change = try XCTUnwrap(RendererChange(in: bottle, group: try group(.dxmt, engine), games: users,
                                                  action: .choose(old), store: renderers))
        XCTAssertEqual(change.affected, [users[1]])
        try await bottles.applyRendererChange(change)
        let saved = try bottles.get("Games")
        XCTAssertEqual(saved.rendererPackages["dxmt"], old)
        XCTAssertNil(saved.settings.rendererPackages["dxmt"])
        XCTAssertEqual(saved.applying(users[0].graphics(in: saved.settings)).rendererPackages["dxmt"], latest)
        XCTAssertEqual(users[0].graphics(in: saved.settings).versions["d3dmetal"], .pinned(metal))
        XCTAssertEqual(users[0].graphics(in: saved.settings).mode, .dxmt)
        XCTAssertNotNil(RendererChange(in: saved, group: try group(.dxmt, engine), games: users, action: .update, store: renderers))
    }

    func testReviewRechecksGameScopeAfterStagingAndPreservesUnrelatedEdits() async throws {
        let old = "dxmt-a444716", latest = "dxmt-331c552"
        try stage(old)
        let engine = try fixture("Games")
        let source = try bottles.get("Games")
        let games = [game("steam:1")]
        let change = try XCTUnwrap(RendererChange(in: source, group: try group(.dxmt, engine), games: games,
                                                  action: .update, store: renderers))
        // Another environment downloads the package without accepting it here.
        try stage(latest)
        let original = try Data(contentsOf: source.settingsURL)
        do {
            try await bottles.applyRendererChange(change, stillCurrent: { false })
            XCTFail("The set of games changed while downloading")
        } catch PeatError.failed {}
        XCTAssertEqual(try Data(contentsOf: source.settingsURL), original)
        let store = LibraryStore(paths: paths)
        store.setRendererOverride(.dxmt, for: "steam:1", version: .pinned(old))
        do {
            try await bottles.applyRendererChange(change)
            XCTFail("A legacy game preference changed while reviewing")
        } catch PeatError.failed {}
        XCTAssertEqual(try Data(contentsOf: source.settingsURL), original)
        store.setRendererOverride(nil, for: "steam:1")
        var otherEdit = source
        otherEdit.settings.fpsCap = 72
        try otherEdit.save()
        try await bottles.applyRendererChange(change)
        let current = try bottles.get("Games")
        XCTAssertEqual(current.rendererPackages["dxmt"], latest)
        XCTAssertEqual(current.settings.fpsCap, 72)
    }

    func testScopedChoicesSurviveRenameAndMoveWithAnEpicInstallation() throws {
        _ = try fixture("Before")
        _ = try fixture("Other")
        let uuid = UUID()
        let old = "pin:Before:\(uuid)"
        var bottle = try bottles.get("Before")
        bottle.settings.chooseGameVersion("dxmt-a444716", for: .dxmt, itemID: old, legacy: nil, keep: true)
        bottle.settings.chooseGameVersion("d3dmetal-4.0b3", for: .d3dmetal, itemID: "epic:game", legacy: nil)
        try bottle.save()
        let renamed = try bottles.rename("Before", to: "After")
        XCTAssertEqual(renamed.settings.graphics(for: "pin:After:\(uuid)", legacy: nil).versions["dxmt"], .pinned("dxmt-a444716"))
        XCTAssertNil(try bottles.get("Other").settings.gameGraphics["epic:game"])
        try bottles.moveGameGraphics("epic:game", from: renamed.name, to: "Other")
        XCTAssertNil(try bottles.get(renamed.name).settings.gameGraphics["epic:game"])
        XCTAssertEqual(try bottles.get("Other").settings.gameGraphics["epic:game"]?.versions["d3dmetal"], .selected("d3dmetal-4.0b3"))
    }

    func testAutomaticChoiceUsesTheGameRecommendationAcrossLaunchers() throws {
        let row = try JSONDecoder().decode(GameDBEntry.self, from: Data(#"{"id":"test","title":"Test","status":"community","renderer":"d3dmetal"}"#.utf8))
        let vulkan = try JSONDecoder().decode(GameDBEntry.self, from: Data(#"{"id":"test","title":"Test","status":"community","renderer":"d3dmetal","nativeVulkan":true}"#.utf8))
        var settings = BottleSettings(name: "Games", engineID: "wine")
        settings.renderer = .dxmt
        var graphics = GameGraphics()
        graphics.versions["d3dmetal"] = .selected("d3dmetal-4.0b4")
        let recommended = graphics.renderer(in: settings, entry: row)
        XCTAssertNil(recommended.request)
        XCTAssertEqual(recommended.chosen, .d3dmetal)
        XCTAssertEqual(settings.package(for: recommended.chosen, game: graphics), "d3dmetal-4.0b4")
        settings.rendererExplicit = true
        XCTAssertEqual(graphics.renderer(in: settings, entry: row).chosen, .dxmt)
        XCTAssertEqual(graphics.renderer(in: settings, entry: row, recipe: .dxvk).chosen, .dxvk)
        graphics.mode = .d3dmetal
        XCTAssertEqual(graphics.renderer(in: settings, entry: row, recipe: .dxvk).chosen, .d3dmetal)
        XCTAssertEqual(graphics.renderer(in: settings, entry: row, requested: .wined3d).chosen, .wined3d)
        XCTAssertEqual(graphics.renderer(in: settings, entry: vulkan).chosen, .dxmt)
    }
}
