import XCTest
@testable import PeatKit

final class RendererManifestTests: XCTestCase {
    func testZstandardRendererWithoutDeclaredSizeOrExternalDecoder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Peat test \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // A tar stream piped through zstd, with a file spanning three output buffers.
        let bytes = try XCTUnwrap(Data(base64Encoded: "KLUv/QRY9AIA1ANvdmVybGF5L3g4Nl82NC13aW5kb3dzL2R4Z2kuZGxsADAwMDA2NDQwMDAxNDEzNDc3ACAwdXN0YXIAMDBBCwD8/bhcAICCBBMAIMMY4A+Ih8LCzQODGyuXQaDgCQIAEEECABBBZQAAEEEAAgD8BXrhV8EVPEk51g=="))
        let archive = root.appending(path: "dxvk.tar.zst")
        try bytes.write(to: archive)
        try ZstandardArchive.withTarFile(archive, in: root) { tar in
            XCTAssertNotEqual(tar, archive)
            try Shell.run("/usr/bin/tar", ["-xf", tar.path, "-C", root.path], env: ["PATH": "/usr/bin:/bin"])
        }
        XCTAssertEqual(try Data(contentsOf: root.appending(path: "overlay/x86_64-windows/dxgi.dll")),
                       Data(repeating: 65, count: 393216))
        try bytes.dropLast().write(to: archive)
        XCTAssertThrowsError(try ZstandardArchive.withTarFile(archive, in: root) { _ in
            XCTFail("Truncated frames must never reach tar")
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["dxvk.tar.zst", "overlay"])
    }

    private func fixture(link: Bool = false) throws -> (RendererStore, RendererManifest) {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        let folder = root.appending(path: "overlay/x86_64-windows")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data("fixture".utf8).write(to: folder.appending(path: "dxgi.dll"))
        if link {
            try fm.createSymbolicLink(atPath: folder.appending(path: "outside").path, withDestinationPath: "../../outside")
        }
        let archive = root.appending(path: "test.tar.gz")
        try Shell.run("/usr/bin/tar", ["-czf", archive.path, "-C", root.path, "overlay"])
        let store = RendererStore(paths: PeatPaths(home: root.appending(path: "home")))
        let wine = try XCTUnwrap(BundledData.shared.defaultEngine.components["wine"]?.sha256)
        let component = EngineManifest.Component(kind: "renderer", url: archive, sha256: try store.sha256(of: archive),
                                                 extract: .init(subpath: "overlay", into: "renderers/mullion/wine"))
        let manifest = RendererManifest(id: "local-mullion-r1", renderer: .mullion, version: "0.5.1 local",
                                        arch: "x86_64", wineSHA256: [wine], components: ["mullion": component])
        return (store, manifest)
    }

    func testEveryCatalogReleaseHasAPortableManifestAndReservedID() throws {
        for package in try BundledData.shared.rendererPackages {
            let json = try JSONEncoder.peat.encode(EngineManifestDocument(renderers: [package.manifest]))
            let document = try JSONDecoder.peat.decode(EngineManifestDocument.self, from: json)
            try document.validate()
            let manifest = try XCTUnwrap(document.renderers.first)
            try manifest.validate()
            XCTAssertEqual(manifest.displayName, package.displayName)
            XCTAssertThrowsError(try manifest.validateForCustomImport(reservedIDs: [package.id.uppercased()]))
        }
    }

    @MainActor
    func testTrustReviewInstallsTheSnapshotAndOnlyAnExactCompatiblePinUsesIt() async throws {
        let (store, manifest) = try fixture()
        let url = store.paths.home.deletingLastPathComponent().appending(path: "renderer.json")
        let data = try BundledData.shared
        let installer = EngineManifestInstaller(paths: store.paths)
        let document = EngineManifestDocument(engines: [data.defaultEngine], renderers: [manifest])
        try JSONEncoder.peat.encode(document).write(to: url)
        let suite = "PeatTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let flow = CustomEngineImport(defaults: defaults)
        XCTAssertFalse(flow.isEnabled)
        flow.enableAfterWarning()
        let stale = try await flow.review(from: url, in: installer)
        flow.disable()
        flow.enableAfterWarning()
        do {
            try await flow.install(stale, selecting: stale.availableIDs)
            XCTFail("Disabling renderer imports must invalidate the review")
        } catch is CancellationError {}
        let review = try await flow.review(from: url, in: installer)
        try Data("changed".utf8).write(to: url)
        XCTAssertEqual(review.unavailable[data.defaultEngine.id], .reserved)
        XCTAssertEqual(review.availableIDs, [manifest.id])
        try await flow.install(review, selecting: [manifest.id])
        XCTAssertTrue(try EngineStore(paths: store.paths).installedEngines().isEmpty)
        let imported = try XCTUnwrap(store.availablePackages().first { $0.id == manifest.id })
        flow.disable()
        XCTAssertTrue(imported.isCustom)
        XCTAssertFalse(imported.isStandard)
        XCTAssertTrue(try store.reservedIDs().contains(imported.id))
        let packages = try RendererStore(paths: store.paths).availablePackages()
        let wine = data.defaultEngine
        XCTAssertEqual(wine.rendererVersions(for: .mullion, in: packages).map(\.id), ["mullion-0.5.1", imported.id])
        let engine = InstalledEngine(manifest: wine, root: store.paths.engine(wine.id))
        XCTAssertNil(engine.selectedPackage(for: .mullion))
        XCTAssertEqual(engine.graphicsChoices.filter { $0.mode == .mullion }.count, 1)
        XCTAssertEqual(engine.graphicsChoices.first { $0.mode == .mullion }?.download?.id, "mullion-0.5.1")
        let pinned = engine.selecting(["mullion": imported.id])
        XCTAssertEqual(pinned.selectedPackage(for: .mullion)?.id, imported.id)
        XCTAssertEqual(pinned.graphicsName(.mullion), imported.displayName)
        var settings = BottleSettings(name: "test", engineID: wine.id)
        settings.rendererPackages["mullion"] = imported.id
        settings.adaptGraphics(to: engine)
        XCTAssertEqual(settings.rendererPackages["mullion"], imported.id)
        var other = wine
        other.components["wine"]?.sha256 = String(repeating: "f", count: 64)
        XCTAssertTrue(other.compatibleRenderers(in: [imported]).isEmpty)
        other = wine
        other.arch = "arm64"
        XCTAssertTrue(other.compatibleRenderers(in: [imported]).isEmpty)
        XCTAssertTrue(data.engines.filter { $0.family != .wine }.allSatisfy { $0.compatibleRenderers(in: [imported]).isEmpty })
    }

    func testRemovingAnUnusedImportAllowsReimportWithoutDeletingItsSource() async throws {
        let (store, manifest) = try fixture()
        let package = try await store.install(manifest)
        XCTAssertNotNil(package.removalWarning)
        let library = LibraryStore(paths: store.paths)
        library.setRendererOverride(.mullion, for: "game", version: .pinned(package.id))
        XCTAssertThrowsError(try store.remove(package.id))
        library.setRendererOverride(nil, for: "game")
        try store.remove(package.id)
        XCTAssertFalse(try store.reservedIDs().contains(package.id))
        XCTAssertFalse(try store.availablePackages().contains { $0.id == package.id })
        let reinstalled = try await store.install(manifest)
        XCTAssertTrue(store.installed(reinstalled))
    }

    func testMixedDocumentCanInstallBothOrOnlyOneAndRetryWithoutOverwriting() async throws {
        let (store, renderer) = try fixture()
        let root = store.paths.home.deletingLastPathComponent()
        for file in InstalledEngine.requiredFiles {
            let url = root.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: url)
        }
        let archive = root.appending(path: "wine.tar.gz")
        try Shell.run("/usr/bin/tar", ["-czf", archive.path, "-C", root.path, "engine"])
        let wine = EngineManifest.Component(kind: "engine", url: archive, sha256: try store.sha256(of: archive),
                                            extract: .init(subpath: "engine", into: "engine"))
        let engine = EngineManifest(id: "test-wine", displayName: "Test Wine", arch: "x86_64", minMacOS: "14.0",
                                    runtimeFamily: .wine, components: ["wine": wine])
        var overlay = renderer
        overlay.wineSHA256 = [wine.sha256]
        let document = EngineManifestDocument(engines: [engine], renderers: [overlay])
        try document.validate()
        let installer = EngineManifestInstaller(paths: store.paths)
        try await installer.install(document, selecting: [overlay.id])
        XCTAssertTrue(try EngineStore(paths: store.paths).installedEngines().isEmpty)
        XCTAssertEqual(try installer.unavailable(in: document), [overlay.id: .installed])
        try await installer.install(document, selecting: [engine.id])
        let installed = try EngineStore(paths: store.paths).engine(engine.id)
        XCTAssertTrue(installed.isComplete)
        XCTAssertNil(installed.selectedPackage(for: .mullion))
        XCTAssertEqual(installed.selecting(["mullion": overlay.id]).selectedPackage(for: .mullion)?.id, overlay.id)
        let second = EngineManifestInstaller(paths: PeatPaths(home: root.appending(path: "second")))
        try await second.install(document, selecting: [engine.id, overlay.id])
        XCTAssertEqual(try second.unavailable(in: document), [engine.id: .installed, overlay.id: .installed])
        overlay.id = engine.id.uppercased()
        XCTAssertThrowsError(try EngineManifestDocument(engines: [engine], renderers: [overlay]).validate())
        XCTAssertThrowsError(try EngineManifestDocument().validate())
    }

    func testMalformedAndRemoteLocalReferencesAreRejected() async throws {
        let (_, document) = try fixture()
        for change in [
            { $0.id = "../escape" }, { $0.id = "standard" }, { $0.renderer = .wined3d },
            { $0.components["mullion"]?.extract?.into = "engine" },
            { $0.components["mullion"]?.extract?.subpath = "../outside" },
            { $0.components["mullion"]?.kind = "engine" }, { $0.wineSHA256 = ["short"] },
            { $0.components["mullion"]?.url = URL(string: "https://user:password@example.org/archive")! }
        ] as [(inout RendererManifest) -> Void] {
            var bad = document
            change(&bad)
            XCTAssertThrowsError(try bad.validate())
        }
        let contents = try JSONEncoder.peat.encode(EngineManifestDocument(renderers: [document]))
        do {
            _ = try await CustomEngineImport.load(from: URL(string: "https://example.org/renderer.json")!) { url in
                (contents, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            XCTFail("A web manifest must never read a local archive")
        } catch is PeatError {}
    }

    func testInvalidArchivesAndExistingPinsCannotPublishAnImport() async throws {
        for link in [false, true] {
            let (store, manifest) = try fixture(link: link)
            var bad = manifest
            if !link { bad.components["mullion"]?.sha256 = String(repeating: "a", count: 64) }
            do {
                try await store.install(bad)
                XCTFail("Published an invalid archive")
            } catch is PeatError {}
            XCTAssertFalse(try store.availablePackages().contains(where: \.isCustom))
            LibraryStore(paths: store.paths).setRendererOverride(.mullion, for: "game", version: .pinned(manifest.id))
            XCTAssertThrowsError(try manifest.validateForCustomImport(reservedIDs: store.reservedIDs()))
        }
    }
}
