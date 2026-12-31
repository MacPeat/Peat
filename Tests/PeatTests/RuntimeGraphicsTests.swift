import XCTest
@testable import PeatKit

extension BundledData {
    /// Tests that construct engine-local renderer directories exercise the
    /// legacy layout independently of Peat's current recommended engine.
    static func highballOverlayFixture() throws -> EngineManifest {
        try XCTUnwrap(shared.engines.first { $0.id == "x64-sikarugir10.0_6-r30" })
    }
}

final class RuntimeGraphicsTests: XCTestCase {
    func testWineHQWithFEXGraphicsAndLegacyWineD3DLabels() throws {
        let data = try BundledData.shared
        let profile = try XCTUnwrap(data.engines.first { $0.id == "arm64-wine11.18-r7" })
        XCTAssertEqual(profile.graphicsName(.dxvk), "DXVK 1cad6cd")
        XCTAssertEqual(profile.graphicsName(.vkd3d), "VKD3D-Proton 3.0.1")
        XCTAssertEqual(profile.graphicsName(.wined3d), "WineD3D 11.18")
        XCTAssertEqual(try BundledData.highballOverlayFixture().graphicsName(.wined3d), "WineD3D 10.0")
    }

    func testStandaloneDXVKAndRetiredPins() async throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let engine = InstalledEngine(manifest: data.defaultEngine, root: paths.engine(data.defaultEngine.id))
        let current = try XCTUnwrap(data.rendererPackages.first { $0.mode == .dxvk && $0.isStandard })
        let previous = try XCTUnwrap(data.rendererPackages.first { $0.id == "dxvk-1.10.3" })
        XCTAssertEqual(Set(current.manifest.components.keys), ["dxvk", "d9vk"])
        XCTAssertEqual(current.downloadBytes, current.components["dxvk"]?.size)
        XCTAssertEqual(Set(current.recipeComponents.keys), ["d9vk-modern"])
        XCTAssertTrue(previous.isInstalledOnly)
        XCTAssertFalse(try store.availablePackages().contains { $0.id == previous.id })
        XCTAssertTrue(try store.reservedIDs().contains(previous.id))
        let pinned = engine.selecting(["dxvk": previous.id])
        XCTAssertNil(pinned.selectedPackage(for: .dxvk, installedOnly: false))
        XCTAssertNil(pinned.graphicsChoices.first { $0.mode == .dxvk })
        do {
            try await store.install(previous)
            XCTFail("A retired renderer cannot be downloaded")
        } catch PeatError.missing {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.downloads.path))

        func stage(_ package: RendererPackage) throws {
            for role in ["dxvk", "d9vk"] {
                try FileManager.default.createDirectory(at: store.directory(package).appending(path: "\(role)/wine"),
                                                        withIntermediateDirectories: true)
            }
        }
        try stage(previous)
        XCTAssertTrue(try store.availablePackages().contains { $0.id == previous.id })
        XCTAssertEqual(engine.selectedPackage(for: .dxvk)?.id, previous.id)
        let choices = engine.manifest.rendererVersionGroups(in: try store.availablePackages(), installed: [previous.id])
        let dxvk = try XCTUnwrap(choices.first { $0.id == .dxvk })
        XCTAssertEqual(dxvk.name, "DXVK")
        XCTAssertEqual(dxvk.versions.map(\.id), [current.id, previous.id])
        XCTAssertEqual(dxvk.recommendedID, current.id)
        XCTAssertEqual(dxvk.defaultInstalledID, previous.id)
        var settings = BottleSettings(name: "Games", engineID: engine.id)
        XCTAssertEqual(engine.proposedRendererUpdates(for: settings, in: data.rendererPackages, installed: [previous.id]).first?.id, current.id)
        try stage(current)
        XCTAssertEqual(engine.selectedPackage(for: .dxvk)?.id, current.id)
        XCTAssertEqual(pinned.selectedPackage(for: .dxvk)?.id, previous.id)
        XCTAssertNil(engine.rendererDir("d9vk-modern"))
        settings.rendererPackages["dxvk"] = previous.id
        XCTAssertTrue(engine.proposedRendererUpdates(for: settings, in: data.rendererPackages, installed: [previous.id]).isEmpty)
    }

    func testMetalVulkanIsSeparateFromStandardRenderers() async throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let metal = try XCTUnwrap(data.rendererPackages.first { $0.id == "metalvulkan-14.0" })
        XCTAssertFalse(metal.isStandard)
        XCTAssertEqual(metal.mode, .vkd3d)
        func stage(_ package: RendererPackage, role: String) throws {
            try FileManager.default.createDirectory(at: store.directory(package).appending(path: "\(role)/wine"),
                                                    withIntermediateDirectories: true)
        }
        for package in data.rendererPackages where package.isStandard {
            XCTAssertFalse(package.components.keys.contains { $0.hasPrefix("metalvulkan-") })
            try stage(package, role: package.mode.rawValue)
            if package.mode == .dxvk { try stage(package, role: "d9vk") }
        }
        let hosts = data.engines.filter { $0.family == .wine }
        XCTAssertFalse(hosts.isEmpty)
        for manifest in hosts {
            try await store.prepare(for: manifest)
            let engine = InstalledEngine(manifest: manifest, root: paths.engine(manifest.id))
            XCTAssertEqual(engine.graphicsChoices.first { $0.mode == .vkd3d }?.download?.id, metal.id)
            XCTAssertFalse(engine.canRun(.vkd3d))
        }
        try stage(metal, role: "vkd3d")
        let update = try XCTUnwrap(data.rendererPackages.first { $0.id == "metalvulkan-14.1" })
        XCTAssertFalse(update.isStandard)
        try stage(update, role: "vkd3d")
        for manifest in hosts {
            let engine = InstalledEngine(manifest: manifest, root: paths.engine(manifest.id))
            let bottle = Bottle(url: paths.home, settings: BottleSettings(name: "Graphics", engineID: engine.id))
            XCTAssertEqual(Renderer.defaultMode(for: engine), .dxmt)
            let env = try bottle.environment(engine: engine, renderer: .vkd3d)
            XCTAssertEqual(manifest.rendererVersions(for: .vkd3d).map(\.id), [update.id, metal.id])
            var settings = bottle.settings
            settings.rendererPackages["vkd3d"] = update.id
            let pinned = Bottle(url: paths.home, settings: settings)
            let updated = try pinned.environment(engine: engine, renderer: .vkd3d)
            for (environment, package) in [(env, metal), (updated, update)] {
                let wine = store.directory(package).appending(path: "vkd3d/wine")
                let windows = "Z:" + wine.path.replacingOccurrences(of: "/", with: "\\")
                XCTAssertEqual(environment["WINEDLLPATH_PREPEND"], wine.path)
                XCTAssertEqual(environment["DYLD_LIBRARY_PATH"], wine.appending(path: "x86_64-unix/metalvulkan").path)
                XCTAssertEqual(environment["WINEPATH"], "\(windows)\\x86_64-windows;\(windows)\\i386-windows")
            }
            for mode in [Renderer.dxmt, .dxvk, .wined3d] {
                let other = try bottle.environment(engine: engine, renderer: mode)
                XCTAssertNil(other["DYLD_LIBRARY_PATH"])
                XCTAssertNil(other["WINEPATH"])
                XCTAssertFalse(other.values.contains { $0.contains(metal.id) })
            }
        }
    }

    func testVersionListsRespectWineBuildAndBundledGraphics() throws {
        let data = try BundledData.shared
        let crossOver = try XCTUnwrap(data.engines.first { $0.id == "x64-crossover26.3-r39" })
        let legacy = try XCTUnwrap(data.engines.first { $0.id == "x64-crossover26.3-r36" })
        let sikarugir = try XCTUnwrap(data.engines.first { $0.id == "x64-sikarugir10.0_6-r33" })
        XCTAssertEqual(crossOver.rendererVersions(for: .d3dmetal).map(\.id), ["d3dmetal-4.0b4", "d3dmetal-4.0b3"])
        XCTAssertEqual(sikarugir.rendererVersions(for: .d3dmetal).map(\.id),
                       ["d3dmetal-4.0b4", "d3dmetal-4.0b3", "d3dmetal-4.0b2"])
        XCTAssertTrue(legacy.rendererVersions(for: .d3dmetal).isEmpty)
        XCTAssertTrue(data.engines.filter { $0.family == .metalSharp }.allSatisfy { $0.rendererVersions(for: .d3dmetal).isEmpty })
        let groups = RendererPackage.downloadGroups(data.rendererPackages)
        let dxmt = groups.filter { $0.first?.mode == .dxmt }
        XCTAssertEqual(dxmt.map { $0.map(\.id) }, [["dxmt-331c552", "dxmt-a444716"]])
        XCTAssertEqual(crossOver.rendererVersions(for: .dxmt).map(\.id), ["dxmt-331c552", "dxmt-a444716"])
        XCTAssertEqual(sikarugir.rendererVersions(for: .dxmt).map(\.id), ["dxmt-331c552"])
        let choices = sikarugir.rendererVersionGroups(in: data.downloadableRenderers, installed: [])
        XCTAssertEqual(choices.count, Set(choices.map(\.id)).count)
        XCTAssertEqual(choices.first { $0.id == .dxmt }?.versions.map(\.id), ["dxmt-331c552"])
        XCTAssertEqual(choices.first { $0.id == .vkd3d }?.name, "MetalVulkan")
        XCTAssertFalse(choices.flatMap(\.versions).contains(where: \.isInstalledOnly))
        XCTAssertTrue(legacy.rendererVersionGroups(in: data.rendererPackages, installed: []).isEmpty)
        XCTAssertEqual(groups.first { $0.first?.mode == .d3dmetal }?.map(\.id),
                       sikarugir.rendererVersions(for: .d3dmetal).map(\.id))
    }

    func testWineMetalGLExposesBothModuleDirectoriesOnlyForSelectedVersion() throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let manifest = try XCTUnwrap(data.engines.first { $0.id == "x64-crossover26.3-r40" })
        let engine = InstalledEngine(manifest: manifest, root: paths.engine(manifest.id))
        let packages = manifest.rendererVersions(for: .winemetalgl)
        XCTAssertEqual(packages.count, 2)
        for package in packages {
            let wine = store.directory(package).appending(path: "winemetalgl/wine")
            try FileManager.default.createDirectory(at: wine, withIntermediateDirectories: true)
        }
        for package in packages {
            var settings = BottleSettings(name: "Graphics", engineID: engine.id)
            settings.rendererPackages["winemetalgl"] = package.id
            let bottle = Bottle(url: paths.home, settings: settings)
            let env = try bottle.environment(engine: engine, renderer: .winemetalgl)
            let wine = store.directory(package).appending(path: "winemetalgl/wine").path
            let windows = "Z:" + wine.replacingOccurrences(of: "/", with: "\\")
            XCTAssertEqual(env["WINEDLLPATH_PREPEND"], wine)
            XCTAssertEqual(env["WINEPATH"], "\(windows)\\x86_64-windows;\(windows)\\i386-windows")
            XCTAssertNil(env["DYLD_LIBRARY_PATH"])
            XCTAssertNil(try bottle.environment(engine: engine, renderer: .wined3d)["WINEPATH"])
        }
    }

    func testWineMetalGLKeepsExistingSelectionAndHonorsExplicitVersion() throws {
        let data = try BundledData.shared
        for manifest in data.engines where manifest.family == .wine {
            let versions = manifest.rendererVersions(for: .winemetalgl)
            XCTAssertEqual(versions.map(\.id), ["winemetalgl-4.10.0", "winemetalgl-4.9.1"])
            XCTAssertTrue(versions.allSatisfy { !$0.isStandard })
            let resolver = manifest.resolver(packages: data.rendererPackages)
            XCTAssertEqual(resolver.select(.winemetalgl, installed: { _ in true })?.id, "winemetalgl-4.9.1")
            let pin = "winemetalgl-4.10.0"
            XCTAssertEqual(resolver.select(.winemetalgl, pin: pin, installed: { _ in true })?.id, pin)
            XCTAssertNil(resolver.select(.winemetalgl, pin: pin, installed: { $0 != pin }))
        }
    }

    func testExistingCrossOverDXMTKeepsWorkingUntilUpdated() throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let engine = InstalledEngine(manifest: data.defaultEngine, root: paths.engine(data.defaultEngine.id))
        let versions = engine.manifest.rendererVersions(for: .dxmt)
        let current = try XCTUnwrap(versions.first { $0.id == "dxmt-331c552" })
        let previous = try XCTUnwrap(versions.first { $0.id == "dxmt-a444716" })
        let pinned = engine.selecting(["dxmt": previous.id])
        XCTAssertEqual(engine.selectedPackage(for: .dxmt, installedOnly: false)?.id, current.id)
        XCTAssertNil(pinned.selectedPackage(for: .dxmt))
        try FileManager.default.createDirectory(at: store.directory(previous).appending(path: "dxmt/wine"),
                                                withIntermediateDirectories: true)
        XCTAssertEqual(engine.selectedPackage(for: .dxmt)?.id, previous.id)
        var settings = BottleSettings(name: "Games", engineID: engine.id)
        XCTAssertEqual(engine.proposedRendererUpdates(for: settings, in: versions, installed: [previous.id]).first?.id, current.id)
        settings.rendererPackages["dxmt"] = previous.id
        XCTAssertTrue(engine.proposedRendererUpdates(for: settings, in: versions, installed: [previous.id]).isEmpty)
        try FileManager.default.createDirectory(at: store.directory(current).appending(path: "dxmt/wine"),
                                                withIntermediateDirectories: true)
        XCTAssertEqual(engine.selectedPackage(for: .dxmt)?.id, current.id)
        XCTAssertEqual(pinned.selectedPackage(for: .dxmt)?.id, previous.id)
    }

    func testGameVersionOverridesOnlyItsOwnLaunchAndSurvivesReload() throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let library = LibraryStore(paths: paths)
        let engine = InstalledEngine(manifest: data.defaultEngine, root: paths.engine(data.defaultEngine.id))
        let previous = try XCTUnwrap(data.rendererPackages.first { $0.id == "d3dmetal-4.0b3" })
        let standard = try XCTUnwrap(data.rendererPackages.first { $0.id == "d3dmetal-4.0b4" })
        for package in [previous, standard] {
            try FileManager.default.createDirectory(at: store.directory(package).appending(path: "d3dmetal/wine"),
                                                    withIntermediateDirectories: true)
        }
        try store.accept(license: "apple-gptk-license-2023-08-17")
        var bottle = Bottle(url: paths.home, settings: BottleSettings(name: "Steam", engineID: engine.id))
        bottle.settings.engineVersionPinned = true
        library.setRendererOverride(.d3dmetal, for: "steam:1", version: .pinned(previous.id))
        library.setRendererOverride(.d3dmetal, for: "steam:2")
        let games = LibraryStore(paths: paths).rendererPreferences()
        let first = bottle.applying(games["steam:1"])
        let second = bottle.applying(games["steam:2"])
        try first.validateRendererVersion(for: .d3dmetal, in: engine)
        let old = try first.environment(engine: engine, renderer: .d3dmetal)
        let current = try second.environment(engine: engine, renderer: .d3dmetal)
        XCTAssertTrue(try XCTUnwrap(old["WINEDLLPATH_PREPEND"]).contains(previous.id))
        XCTAssertTrue(try XCTUnwrap(current["WINEDLLPATH_PREPEND"]).contains(standard.id))
        XCTAssertNotNil(SteamRestart.reason(live: old, wanted: current, wantedRenderer: "D3DMetal"))
        try first.save()
        let saved = try Bottle.load(paths.home)
        XCTAssertTrue(saved.settings.engineVersionPinned)
        XCTAssertTrue(saved.rendererPackages.isEmpty)
        bottle.settings.rendererPackages["d3dmetal"] = previous.id
        library.setRendererOverride(.d3dmetal, for: "steam:1", version: .recommended)
        let recommended = bottle.applying(library.rendererPreferences()["steam:1"])
        XCTAssertNil(recommended.rendererPackages["d3dmetal"])
        XCTAssertEqual(bottle.applying(games["steam:2"]).rendererPackages["d3dmetal"], previous.id)
        library.setRendererOverride(.d3dmetal, for: "steam:1", version: .pinned("missing"))
        let stale = bottle.applying(library.rendererPreferences()["steam:1"])
        XCTAssertThrowsError(try stale.validateRendererVersion(for: .d3dmetal, in: engine))
        library.rekey(from: "steam:1", to: "other", bottle: nil)
        XCTAssertEqual(library.rendererPreferences()["other"]?.version, .pinned("missing"))
        library.rekey(from: "other", to: "steam:2", bottle: nil)
        XCTAssertNil(library.rendererPreferences()["steam:2"]?.version)
        library.setRendererOverride(.d3dmetal, for: "steam:1", version: .pinned(previous.id))
        library.setRendererOverride(.dxmt, for: "steam:1")
        XCTAssertNil(library.rendererPreferences()["steam:1"]?.version)
        library.setRendererOverride(nil, for: "steam:1")
        XCTAssertNil(library.rendererPreferences()["steam:1"])
    }

    func testWineAndRenderersAreIndependent() throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let d3d = try XCTUnwrap(data.rendererPackages.first { $0.id == "d3dmetal-4.0b4" })
        let previous = try XCTUnwrap(data.rendererPackages.first { $0.id == "d3dmetal-4.0b3" })
        XCTAssertTrue(d3d.isStandard)
        XCTAssertFalse(previous.isStandard)
        try FileManager.default.createDirectory(at: store.directory(previous).appending(path: "d3dmetal/wine"),
                                                withIntermediateDirectories: true)
        let shared = store.directory(d3d).appending(path: "d3dmetal/wine")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        for manifest in data.engines.filter({ $0.family == .wine }) {
            XCTAssertFalse(manifest.components.values.contains { $0.kind == "renderer" })
            let engine = InstalledEngine(manifest: manifest, root: paths.engine(manifest.id))
            XCTAssertEqual(engine.selectedPackage(for: .d3dmetal)?.id, d3d.id)
            let pinned = engine.selecting(["d3dmetal": previous.id])
            var settings = BottleSettings(name: "Games", engineID: engine.id)
            XCTAssertEqual(engine.proposedRendererUpdates(for: settings, in: data.rendererPackages, installed: [previous.id]).first?.id, d3d.id)
            settings.rendererPackages["d3dmetal"] = previous.id
            XCTAssertTrue(engine.proposedRendererUpdates(for: settings, in: data.rendererPackages, installed: [previous.id]).isEmpty)
            settings.rendererPackages = [:]
            XCTAssertTrue(engine.proposedRendererUpdates(for: settings, in: data.rendererPackages, installed: [previous.id, d3d.id]).isEmpty)
            XCTAssertEqual(pinned.selectedPackage(for: .d3dmetal)?.id, previous.id)
            XCTAssertEqual(pinned.graphicsName(.d3dmetal), "D3DMetal 4.0 beta 3")
            XCTAssertFalse(engine.canRun(.mullion))
            let options = engine.graphicsChoices
            XCTAssertEqual(manifest.graphicsChoices(in: store).map(\.name), options.map(\.name))
            XCTAssertEqual(Set(options.map(\.mode)).count, options.count)
            XCTAssertEqual(options.first { $0.mode == .d3dmetal }?.name, "D3DMetal 4.0 beta 4")
            XCTAssertNil(options.first { $0.mode == .d3dmetal }?.download)
            XCTAssertEqual(options.first { $0.mode == .mullion }?.download?.id, "mullion-0.5.1")
            XCTAssertEqual(options.first { $0.mode == .vkd3d }?.name, "MetalVulkan 14.0")
            XCTAssertEqual(options.first { $0.mode == .dxmt }?.name, "DXMT 331c552")
            XCTAssertNil(engine.rendererDir("d3dmetal"))
            XCTAssertNil(engine.selecting(["d3dmetal": "missing"]).selectedPackage(for: .d3dmetal))
        }
        try store.accept(license: "apple-gptk-license-2023-08-17")
        let engine = InstalledEngine(manifest: data.defaultEngine, root: paths.engine(data.defaultEngine.id))
        XCTAssertEqual(engine.rendererDir("d3dmetal")?.path, shared.deletingLastPathComponent().path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: engine.root.path))
        let legacy = try BundledData.highballOverlayFixture()
        XCTAssertFalse(InstalledEngine(manifest: legacy, root: paths.engine(legacy.id)).ships("d3dmetal"))
    }

    func testMetalSharp18ProfilesUseMatchingSignedApplicationArchives() throws {
        let data = try BundledData.shared
        for (prefix, arch) in [("arm64", "arm64"), ("x64", "x86_64")] {
            let id = "\(prefix)-metalsharp18.0.1-r1"
            let profile = try XCTUnwrap(data.engines.first { $0.id == id })
            XCTAssertEqual(profile.family, .metalSharp)
            XCTAssertEqual(profile.arch, arch)
            let wine = try XCTUnwrap(profile.components["wine"])
            XCTAssertEqual(wine.url.lastPathComponent, "MetalSharp-Wine-18.0.1-\(arch).zip")
        }
    }

    func testMetalSharpUsesItsOwnLauncherAndGraphics() throws {
        let data = try BundledData.shared
        let profiles = data.engines.filter { $0.family == .metalSharp }
        let current = try XCTUnwrap(data.engineFamilies.first { $0.id == "metalsharp" })
        XCTAssertEqual(Set(current.profiles), ["arm64-metalsharp17.0-r1", "x64-metalsharp17.0-r1"])
        XCTAssertEqual(Set(profiles.map(\.arch)), ["arm64", "x86_64"])
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        for manifest in profiles {
            let engine = InstalledEngine(manifest: manifest, root: home.appending(path: "engines/\(manifest.id)"))
            XCTAssertFalse(manifest.adapter.needsPeatLoader)
            XCTAssertTrue(engine.wineBinary.path.hasSuffix(".app/Contents/MacOS/wine"))
            XCTAssertEqual(manifest.requiresRosetta, !manifest.isNativeARM64)
            XCTAssertEqual(Renderer.defaultMode(for: engine), .mullion)
            XCTAssertEqual(Renderer.forDirect3D12Only(chosen: .mullion, engine: engine), .mullion)
            XCTAssertNil(engine.rendererDir("dxvk"))
            XCTAssertTrue(engine.graphicsChoices.allSatisfy { $0.download == nil })
            XCTAssertEqual(manifest.graphicsChoices(in: engine.rendererStore).map(\.name), engine.graphicsChoices.map(\.name))
            // Staged and historical profiles must not inherit the current build's versions.
            let expected = current.profiles.contains(manifest.id)
                ? ["Mullion aaa41972", "DXVK 3.2.1", "MetalVulkan 14.0", "D3DMetal 4.0 beta 4", "WineD3D · WineMetalGL 4.9.1"]
                : ["Mullion", "DXVK", "vkd3d-proton", "D3DMetal", "WineD3D"]
            XCTAssertEqual(engine.graphicsChoices.map(\.name), expected)
            XCTAssertThrowsError(try Renderer.d3dmetal.environment(engine: engine))
            let bottle = Bottle(url: home, settings: BottleSettings(name: "test", engineID: engine.id))
            for (mode, backend) in [(Renderer.mullion, "dxmt"), (.dxvk, "dxvk"), (.vkd3d, "vkd3d"), (.wined3d, "wine")] {
                let env = try bottle.environment(engine: engine, renderer: mode)
                XCTAssertEqual(env["GRAPHICS_BACKEND"], backend)
                XCTAssertNil(env["WINEDLLPATH_PREPEND"])
                XCTAssertNil(env["DYLD_FALLBACK_LIBRARY_PATH"])
                XCTAssertEqual(SteamRestart.rendererName(ofLive: env), mode.rawValue)
            }
        }
        XCTAssertNotNil(SteamRestart.reason(live: ["GRAPHICS_BACKEND": "dxmt"],
                                            wanted: ["GRAPHICS_BACKEND": "vkd3d"], wantedRenderer: "MetalVulkan"))
    }
}
