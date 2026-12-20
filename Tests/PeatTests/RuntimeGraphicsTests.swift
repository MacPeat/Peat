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
    func testWineAndRenderersAreIndependent() throws {
        let data = try BundledData.shared
        let paths = PeatPaths(home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let store = RendererStore(paths: paths)
        let d3d = try XCTUnwrap(data.rendererPackages.first { $0.id == "d3dmetal-4.0b3" })
        let shared = store.directory(d3d).appending(path: "d3dmetal/wine")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        for manifest in data.engines.filter({ $0.family == .wine }) {
            XCTAssertFalse(manifest.components.values.contains { $0.kind == "renderer" })
            let engine = InstalledEngine(manifest: manifest, root: paths.engine(manifest.id))
            XCTAssertEqual(engine.selectedPackage(for: .d3dmetal)?.id, d3d.id)
            XCTAssertFalse(engine.canRun(.mullion))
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

    func testMetalSharpUsesItsOwnLauncherAndGraphics() throws {
        let profiles = try BundledData.shared.engines.filter { $0.family == .metalSharp }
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
