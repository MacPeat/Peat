import XCTest
@testable import PeatKit

final class RendererRemovalTests: XCTestCase {
    private let fm = FileManager.default

    private func fixture(_ ids: [String]) throws -> RendererStore {
        let home = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let store = RendererStore(paths: PeatPaths(home: home))
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let catalog = try BundledData.shared.rendererPackages
        for id in ids {
            let package = try XCTUnwrap(catalog.first { $0.id == id })
            let wine = store.directory(package).appending(path: "\(package.mode.rawValue)/wine")
            try fm.createDirectory(at: wine, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 8192).write(to: wine.appending(path: "fixture.dll"))
        }
        return store
    }

    private func environment(_ store: RendererStore, mode: Renderer, engine: String? = nil) throws -> Bottle {
        let url = store.paths.bottle("Games")
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var settings = BottleSettings(name: "Games", engineID: try engine ?? BundledData.shared.defaultEngine.id)
        settings.renderer = mode
        let bottle = Bottle(url: url, settings: settings)
        try bottle.save()
        return bottle
    }

    func testSettingsKeepsPreviousBuildWithItsRendererEvenWhenPinned() throws {
        let current = "dxmt-331c552", previous = "dxmt-a444716"
        let dxvk = "dxvk-1.10.3-peat-r1", retired = "dxvk-1.10.3"
        let installed: Set<String> = [current, previous, dxvk, retired, "d3dmetal-4.0b4"]
        let store = try fixture(Array(installed))
        var bottle = try environment(store, mode: .d3dmetal)
        bottle.settings.pins = [Pin(name: "Example", path: "test.exe", renderer: .dxvk)]
        let packages = try store.availablePackages()
        func rows(_ mode: Renderer) throws -> [RendererDownloadSection.Row] {
            let used = RendererPackage.inUseIDs(packages, installed: installed, engines: [],
                                                bottles: [bottle], preferences: [:])
            let sections = RendererDownloadSection.grouped(packages, installed: installed, inUse: used)
            return try XCTUnwrap(sections.first { $0.id == mode }?.rows)
        }

        XCTAssertEqual(try rows(.dxmt).map(\.id), [current, previous])
        XCTAssertEqual(try rows(.dxvk).map(\.id), [dxvk, retired])
        for mode in [Renderer.dxmt, .dxvk] {
            XCTAssertEqual(try rows(mode).map(\.status), [.inUse, .unused])
            XCTAssertEqual(try rows(mode).map(\.isPreviousBuild), [false, true])
        }
        XCTAssertEqual(try rows(.d3dmetal).first?.alternatives.map(\.id), ["d3dmetal-4.0b3", "d3dmetal-4.0b2"])
        bottle.settings.rendererPackages["dxmt"] = previous
        XCTAssertEqual(try rows(.dxmt).map(\.status), [.unused, .inUse])
        XCTAssertEqual(try rows(.dxmt).map(\.isPreviousBuild), [false, true])
    }

    func testPreviousDownloadsStayInOtherVersions() throws {
        let packages = try BundledData.shared.rendererPackages
        let groups = RendererDownloadSection.grouped(packages, installed: [], inUse: ["dxmt-331c552"])
        let rows = groups.flatMap(\.rows)
        XCTAssertTrue(rows.allSatisfy { $0.status == .available })
        XCTAssertEqual(rows.first { $0.id == "dxmt-331c552" }?.alternatives.map(\.id), ["dxmt-a444716"])
        XCTAssertFalse(rows.contains { $0.id == "dxmt-a444716" })
        XCTAssertFalse(rows.flatMap { [$0.package] + $0.alternatives }.contains(where: \.isInstalledOnly))
    }

    func testInstalledAlternativesHaveRowsAndOnlyTheRequestedFilesAreRemoved() throws {
        let current = "dxmt-331c552", previous = "dxmt-a444716", retired = "dxvk-1.10.3"
        let store = try fixture([current, previous, "dxvk-1.10.3-peat-r1", retired])
        let bottle = try environment(store, mode: .dxmt)
        let before = try Data(contentsOf: bottle.settingsURL)
        let packages = try store.availablePackages()
        let installed = Set(packages.filter(store.installed).map(\.id))
        let sections = RendererDownloadSection.grouped(packages, installed: installed, inUse: [current])
        let rows = sections.flatMap(\.rows)
        XCTAssertTrue(installed.isSubset(of: Set(rows.map(\.id))))
        XCTAssertEqual(rows.flatMap { [$0.id] + $0.alternatives.map(\.id) }.sorted(), packages.map(\.id).sorted())
        XCTAssertNotNil(packages.first { $0.id == retired }?.removalWarning)
        XCTAssertNil(packages.first { $0.id == previous }?.removalWarning)
        let license = "apple-gptk-license-2023-08-17"
        try store.accept(license: license)
        try fm.createDirectory(at: store.paths.downloads, withIntermediateDirectories: true)
        let cache = store.paths.downloads.appending(path: "archive")
        try before.write(to: cache)
        let old = try XCTUnwrap(packages.first { $0.id == previous })
        XCTAssertGreaterThan(store.diskBytes(of: old), 0)
        try fm.createSymbolicLink(at: store.directory(old).appending(path: "link"), withDestinationURL: cache)
        try store.remove(previous)
        try store.remove(retired)
        XCTAssertFalse(fm.fileExists(atPath: store.directory(old).path))
        XCTAssertThrowsError(try store.remove(previous))
        XCTAssertThrowsError(try store.remove(current))
        let remaining = try store.availablePackages()
        XCTAssertTrue(remaining.contains { $0.id == previous })
        XCTAssertFalse(remaining.contains { $0.id == retired })
        XCTAssertEqual(Set(remaining.filter(store.installed).map(\.id)), [current, "dxvk-1.10.3-peat-r1"])
        XCTAssertEqual(try Data(contentsOf: bottle.settingsURL), before)
        XCTAssertEqual(try Data(contentsOf: cache), before)
        XCTAssertTrue(store.hasAccepted(license))
    }

    func testRechecksEnvironmentAndGamePinsIncludingInactiveAndDamagedCopies() throws {
        let old = "dxmt-a444716", current = "dxmt-331c552"
        let store = try fixture([old, current])
        var bottle = try environment(store, mode: .wined3d)
        let library = LibraryStore(paths: store.paths)
        let installed: Set<String> = [old, current]
        XCTAssertTrue(try RendererPackage.inUseIDs(store.availablePackages(), installed: installed,
                                                   engines: [], bottles: [bottle], preferences: [:]).isEmpty)
        bottle.settings.rendererPackages["dxmt"] = old
        try bottle.save()
        XCTAssertThrowsError(try store.remove(old))
        library.setRendererOverride(.dxmt, for: "steam:1", version: .recommended)
        XCTAssertThrowsError(try store.remove(current))
        library.setRendererOverride(.dxmt, for: "steam:1", version: .pinned(old))
        bottle.settings.rendererPackages = [:]
        try bottle.save()
        XCTAssertThrowsError(try store.remove(old))
        library.setRendererOverride(nil, for: "steam:1")
        // A copy with a missing drive still owns its renderer pins.
        let source = store.paths.home.appending(path: "original")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        bottle.settings.highball = .init(path: source.path, identity: try ImportPrefix.Identity(source))
        bottle.settings.rendererPackages["dxmt"] = old
        try bottle.save()
        XCTAssertTrue(try BottleStore(paths: store.paths).list().isEmpty)
        XCTAssertThrowsError(try store.remove(old))
        try store.remove(current)
    }

    func testModeOnlyChoicesProtectResolvedVersionAndSecondaryOverlays() throws {
        let dxmt = "dxmt-331c552", dxvk = "dxvk-1.10.3-peat-r1", metal = "d3dmetal-4.0b4"
        let store = try fixture([dxmt, dxvk, metal, "metalvulkan-14.0", "mullion-0.5.1", "winemetalgl-4.9.1"])
        var bottle = try environment(store, mode: .d3dmetal, engine: "x64-sikarugir10.0_6-r33")
        bottle.settings.pins = [Pin(name: "Example", path: "test.exe", renderer: .vkd3d)]
        bottle.settings.gameRenderers = ["example": .mullion]
        try bottle.save()
        let library = LibraryStore(paths: store.paths)
        library.setRendererOverride(.winemetalgl, for: "steam:1")
        for id in [metal, dxmt, dxvk, "metalvulkan-14.0", "mullion-0.5.1", "winemetalgl-4.9.1"] {
            XCTAssertThrowsError(try store.remove(id), id)
        }
        bottle.settings.engineID = try BundledData.shared.defaultEngine.id
        try bottle.save()
        try store.remove(dxvk) // CrossOver uses WineD3D for D3D9 in the Metal modes.
        library.setRendererOverride(nil, for: "steam:1")
        try store.remove("winemetalgl-4.9.1")
    }

    func testFallbackAndManualRemovalWithPreviousVersionPresent() throws {
        let current = "dxmt-331c552", previous = "dxmt-a444716"
        let store = try fixture([previous, current])
        let manifest = try BundledData.shared.defaultEngine
        let engine = InstalledEngine(manifest: manifest, root: store.paths.engine(manifest.id))
        let packages = try store.availablePackages()
        let settings = BottleSettings(name: "Games", engineID: engine.id)
        XCTAssertEqual(engine.proposedRendererUpdates(for: settings, in: packages, installed: [previous]).first?.id, current)
        _ = try environment(store, mode: .wined3d)
        try store.remove(current)
        XCTAssertTrue(engine.proposedRendererUpdates(for: settings, in: packages, installed: [previous]).isEmpty)
        XCTAssertEqual(engine.selectedPackage(for: .dxmt)?.id, previous)
        _ = try environment(store, mode: .dxmt)
        XCTAssertThrowsError(try store.remove(previous))
    }

    func testBuiltInEngineDoesNotHoldSharedVersion() throws {
        let store = try fixture(["dxvk-1.10.3-peat-r1"])
        let engine = try XCTUnwrap(BundledData.shared.engines.first { $0.family == .metalSharp })
        _ = try environment(store, mode: .dxvk, engine: engine.id)
        try store.remove("dxvk-1.10.3-peat-r1")
    }

    func testUnavailableDefaultKeepsItsActualFallback() throws {
        let store = try fixture(["dxmt-331c552", "dxvk-1.10.3-peat-r1"])
        var bottle = try environment(store, mode: .vkd3d)
        let manifest = try BundledData.shared.defaultEngine
        let engine = InstalledEngine(manifest: manifest, root: store.paths.engine(manifest.id))
        XCTAssertEqual(try bottle.effectiveRenderer(requested: nil, engine: engine).renderer, .dxmt)
        XCTAssertThrowsError(try store.remove("dxmt-331c552"))
        bottle.settings.rendererPackages["dxmt"] = "missing"
        try bottle.save()
        XCTAssertEqual(try bottle.effectiveRenderer(requested: nil, engine: engine).renderer, .dxvk)
        XCTAssertThrowsError(try store.remove("dxvk-1.10.3-peat-r1"))
        try store.remove("dxmt-331c552")
    }

    func testUnknownPathsDamagedSettingsAndLinkedPackagesRefuseRemoval() throws {
        let id = "dxmt-a444716"
        let store = try fixture([id])
        let bottle = try environment(store, mode: .wined3d)
        for invalid in ["", "..", "../bottles", "licenses", "imported", "unknown"] {
            XCTAssertThrowsError(try store.remove(invalid))
        }
        let library = LibraryStore(paths: store.paths)
        try Data("broken".utf8).write(to: library.fileURL)
        XCTAssertThrowsError(try store.remove(id))
        try fm.removeItem(at: library.fileURL)
        try Data("broken".utf8).write(to: bottle.settingsURL)
        XCTAssertThrowsError(try store.remove(id))
        try fm.removeItem(at: bottle.settingsURL)
        let root = store.paths.renderers.appending(path: id)
        let other = store.paths.home.appending(path: "other")
        try fm.moveItem(at: root, to: other)
        try fm.createSymbolicLink(at: root, withDestinationURL: other)
        XCTAssertThrowsError(try store.remove(id))
        XCTAssertTrue(fm.fileExists(atPath: other.appending(path: "dxmt/wine/fixture.dll").path))
    }
}
