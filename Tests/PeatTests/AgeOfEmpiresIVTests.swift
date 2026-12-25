import XCTest
@testable import PeatKit

final class AgeOfEmpiresIVTests: XCTestCase {
    func testOptionalRecipeSelectsPeatsRuntimeAndIsScopedToTheSteamGame() async throws {
        let catalog = try BundledData.shared
        let db = GameDB(directories: GameDB.defaultDirectories())
        let row = try XCTUnwrap(db[1466860])
        let recipe = try XCTUnwrap(catalog.recipes[row.id])
        XCTAssertTrue(recipe.isOptIn)
        XCTAssertEqual(recipe.requires, ["steam"])
        XCTAssertNil(recipe.renderer)
        XCTAssertEqual(recipe.gameRenderer, .d3dmetal)
        let profile = try XCTUnwrap(catalog.engines.first { $0.id == recipe.engine })
        XCTAssertNotEqual(profile.id, catalog.defaultEngine.id)
        XCTAssertEqual(profile.arch, "x86_64")
        XCTAssertTrue(profile.requiresRosetta)
        XCTAssertTrue(profile.runs(onMacOS: "27.0"))
        // The default CrossOver build already satisfies the verified recipe.
        // An environment on the other Wine line should be offered the same current build.
        XCTAssertNil(recipe.engineToOffer(current: catalog.defaultEngine, known: catalog.engines))
        let sikarugir = try XCTUnwrap(catalog.engines.first { $0.id == "x64-sikarugir10.0_6-r33" })
        let offered = try XCTUnwrap(recipe.engineToOffer(current: sikarugir, known: catalog.engines))
        XCTAssertEqual(offered.id, catalog.defaultEngine.id)
        XCTAssertEqual(offered.id, "x64-crossover26.3-r40")
        XCTAssertNotEqual(try XCTUnwrap(offered.components["wine"]).sha256, try XCTUnwrap(profile.components["wine"]).sha256)
        XCTAssertEqual(offered.components["x87sidecar"]?.sha256, profile.components["x87sidecar"]?.sha256)
        XCTAssertNil(recipe.engineToOffer(current: profile, known: catalog.engines))
        XCTAssertEqual(profile.id, "x64-crossover26.3-r36")
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = InstalledEngine(manifest: profile, root: root)
        var settings = BottleSettings(name: "test", engineID: profile.id)
        settings.renderer = .dxmt
        settings.rendererExplicit = true
        XCTAssertNil(settings.launchRenderer(for: row))
        XCTAssertTrue(settings.environment(forGame: row.id).isEmpty)
        var runner = RecipeRunner(paths: PeatPaths(home: root), engine: engine, bottle: Bottle(url: root, settings: settings))
        _ = try await runner.apply(recipe)
        let bottle = try Bottle.load(root)
        let saved = bottle.settings
        XCTAssertEqual(runner.bottle.settings.launchRenderer(for: row), .d3dmetal)
        XCTAssertEqual(saved.launchRenderer(for: row), .d3dmetal)
        XCTAssertEqual(saved.launchRenderer(for: row, gameOverride: .dxvk), .dxvk)
        let game = saved.environment(forGame: row.id)
        XCTAssertEqual(game, ["HB_AOE4": "1", "ROSETTA_ADVERTISE_AVX": "1"])
        XCTAssertFalse(saved.advertiseAVX)
        XCTAssertNil(saved.environment["ROSETTA_ADVERTISE_AVX"])
        let launch = try bottle.environment(engine: engine, renderer: .wined3d, extra: game)
        XCTAssertEqual(launch["ROSETTA_ADVERTISE_AVX"], "1")
        let other = try bottle.environment(engine: engine, renderer: .wined3d, extra: saved.environment(forGame: "another-game"))
        XCTAssertNil(other["ROSETTA_ADVERTISE_AVX"])
        XCTAssertEqual(saved.renderer, .dxmt)
        XCTAssertTrue(saved.rendererExplicit)
        XCTAssertNil(saved.environment["HB_AOE4"])
        XCTAssertTrue(saved.environment(forGame: "another-game").isEmpty)
        XCTAssertEqual(saved.gameRenderers, [row.id: .d3dmetal])
    }

    func testExistingRecipePicksUpAVXOnNextLaunch() throws {
        let row = try XCTUnwrap(GameDB(directories: GameDB.defaultDirectories())[1466860])
        let recipe = try XCTUnwrap(BundledData.shared.recipes[row.id])
        var settings = BottleSettings(name: "Games", engineID: "x64-crossover26.3-r39")
        settings.recipes = [row.id]
        settings.gameEnvironment[row.id] = ["HB_AOE4": "1"]
        XCTAssertEqual(Recipe.syncScopedEnvironment(of: recipe, in: &settings), ["ROSETTA_ADVERTISE_AVX"])
        XCTAssertEqual(settings.environment(forGame: row.id), ["HB_AOE4": "1", "ROSETTA_ADVERTISE_AVX": "1"])
        XCTAssertFalse(settings.advertiseAVX)
    }
}
