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
}
