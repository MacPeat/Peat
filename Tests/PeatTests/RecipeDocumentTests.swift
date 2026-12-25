import XCTest
@testable import PeatKit

final class RecipeDocumentTests: XCTestCase {
    private let aoe = "age-of-empires-iv-anniversary-edition"

    func testEveryBundledRecipeRoundTripsWithoutDownloadOverrides() throws {
        let data = try BundledData.shared
        for id in data.recipes.keys {
            let original = try data.document(id)
            let file = try data.importRecipe(original.source)
            let legacy = try data.importRecipe(original.resolved)
            XCTAssertEqual(file.id, id)
            XCTAssertEqual(file.source, original.source, id)
            XCTAssertEqual(file.resolved, original.resolved, id)
            XCTAssertEqual(legacy.source, original.source, id)
        }
        let steam = try data.document("steam")
        let json = String(decoding: steam.source, as: UTF8.self)
        XCTAssertTrue(json.contains(#""package""#))
        XCTAssertFalse(json.contains(#""url""#))
    }

    func testImportChecksRendererScopeOnEachRouteIncludingInheritedModes() throws {
        let data = try BundledData.shared
        let engine = data.defaultEngine.id
        let step = #"{"type":"renderer","renderer":"dxmt"}"#
        let note = #"{"type":"note","text":"Hello"}"#
        func document(steps: String, preview: String = "") -> Data {
            Data("""
            {"schemaVersion":1,"id":"\(aoe)","kind":"game","title":"Test","gameRenderer":"dxvk",
             "steps":[\(steps)]\(preview)}
            """.utf8)
        }
        func route(_ fields: String) -> String {
            #","previewRoute":{"engine":"\#(engine)",\#(fields)"steps":[\#(step)]}"#
        }
        for invalid in [document(steps: step),
                        document(steps: note, preview: route("")),
                        document(steps: note, preview: route(#""renderer":null,"#)),
                        document(steps: note, preview: route(#""renderer":"dxmt","gameRenderer":"dxvk","#))] {
            XCTAssertThrowsError(try data.importRecipe(invalid)) { error in
                guard case PeatError.invalid(let message) = error else {
                    return XCTFail("Unexpected error \(error)")
                }
                XCTAssertTrue(message.contains("gameRenderer"), message)
            }
        }
        let ownRoute = try data.importRecipe(document(steps: note, preview: route(#""renderer":"dxmt","#)))
        XCTAssertEqual(ownRoute.recipe.gameRenderer, .dxvk)
        XCTAssertNil(try XCTUnwrap(ownRoute.recipe.route).gameRenderer)
    }

    func testRejectsIncompatibleVersionsUnsafeStepsAndUnknownReferences() throws {
        let data = try BundledData.shared
        let valid = #"{"schemaVersion":1,"id":"my-fix","kind":"tweak","title":"Test","steps":[{"type":"note","text":"Hello"}]}"#
        let changes = [
            (#""schemaVersion":1"#, #""schemaVersion":true"#), (#""schemaVersion":1"#, #""schemaVersion":2"#),
            ("my-fix", "../other"), ("my-fix", aoe), (#""text":"#, #""txt":"#),
            (#""steps":"#, #""requires":["my-fix"],"steps":"#), (#""steps":"#, #""requires":["missing"],"steps":"#),
            (#""steps":"#, #""engine":"nonexistent","steps":"#), (#""steps":"#, #""gameRenderer":"dxmt","steps":"#)
        ]
        for (old, new) in changes {
            let changed = valid.replacingOccurrences(of: old, with: new)
            XCTAssertThrowsError(try data.importRecipe(Data(changed.utf8)), new)
        }
        for step in [
            #"{"type":"file","path":"../outside","contents":"x"}"#,
            #"{"type":"copy","from":"engine/dll","to":"/outside"}"#,
            #"{"type":"winetricks","verbs":["--self-update"]}"#,
            #"{"type":"environment","name":"WINEPREFIX","value":"/tmp"}"#,
            #"{"type":"installer","package":"steam","url":"https://example.test/other.exe"}"#,
            #"{"type":"installer","package":"missing"}"#
        ] {
            let changed = valid.replacingOccurrences(of: #"{"type":"note","text":"Hello"}"#, with: step)
            XCTAssertThrowsError(try data.importRecipe(Data(changed.utf8)), step)
        }
        let legacy = String(decoding: try data.recipeJSON("steam"), as: UTF8.self)
        XCTAssertThrowsError(try data.importRecipe(Data(legacy.replacingOccurrences(of: "https://", with: "https://example.test/").utf8)))
        XCTAssertThrowsError(try data.importRecipe(Data(count: RecipeDocument.byteLimit + 1)))
    }

    func testReviewAndApplyLocalOverrideThenRestoreOnlyThisGame() async throws {
        let data = try BundledData.shared
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let store = LocalRecipeStore(paths: PeatPaths(home: root))
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try data.document(aoe)
        let engine = try XCTUnwrap(data.engines.first { $0.id == original.recipe.engine })
        let json = #"{"schemaVersion":1,"kind":"game","id":"\#(aoe)","title":"Local fix","gameRenderer":"dxvk","steps":[{"type":"environment","name":"TEST_FIX","value":"1"}]}"#
        let local = try data.importRecipe(Data(json.utf8))
        XCTAssertEqual(try store.action(for: local), .overrideBuiltIn)
        XCTAssertThrowsError(try store.save(local, confirming: .add))
        try store.save(local, confirming: .overrideBuiltIn)
        XCTAssertThrowsError(try store.save(local, confirming: .overrideBuiltIn))
        XCTAssertEqual(try store.action(for: local), .replaceLocal)
        XCTAssertEqual(try data.document(aoe).source, original.source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.bottles.path))

        var settings = BottleSettings(name: "Sandbox", engineID: engine.id)
        settings.environment["TEST_FIX"] = "1"
        settings.gameEnvironment["unrelated"] = ["UNCHANGED": "yes"]
        var runner = RecipeRunner(paths: store.paths, engine: InstalledEngine(manifest: engine, root: root),
                                  bottle: Bottle(url: root, settings: settings))
        _ = try await runner.apply(original.recipe)
        _ = try await runner.applyLocal(store.document(aoe))
        try store.save(original, confirming: .replaceLocal)
        let saved = try Bottle.load(root).settings
        XCTAssertEqual(saved.localRecipeRevisions?[aoe], local.revision)
        XCTAssertEqual(saved.environment(forGame: aoe), ["TEST_FIX": "1"])
        XCTAssertEqual(saved.environment["TEST_FIX"], "1")
        XCTAssertEqual(saved.gameRenderers[aoe], .dxvk)
        XCTAssertEqual(saved.recipes, [aoe])
        try store.remove(aoe)
        XCTAssertTrue(try store.entries().isEmpty)
        _ = try await runner.apply(original.recipe)
        let restored = try Bottle.load(root).settings
        XCTAssertFalse(restored.usesLocalRecipe(aoe))
        XCTAssertEqual(restored.environment(forGame: aoe), ["HB_AOE4": "1", "ROSETTA_ADVERTISE_AVX": "1"])
        XCTAssertEqual(restored.environment(forGame: "unrelated"), ["UNCHANGED": "yes"])
        XCTAssertEqual(restored.environment["TEST_FIX"], "1")
        XCTAssertEqual(restored.gameRenderers[aoe], .d3dmetal)
    }

    func testLinkedDirectoriesAndDamagedLocalFilesAreIsolated() throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let store = LocalRecipeStore(paths: PeatPaths(home: root))
        let drive = root.appending(component: "drive_c")
        let fm = FileManager.default
        try fm.createDirectory(at: drive, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createSymbolicLink(at: drive.appending(component: "link"), withDestinationURL: root)
        XCTAssertThrowsError(try RecipeRunner.checkLocalTarget(drive.appending(path: "link/new/file"), driveC: drive))
        XCTAssertNoThrow(try RecipeRunner.checkLocalTarget(drive.appending(path: "safe/new/file"), driveC: drive))
        try fm.createDirectory(at: store.paths.recipes, withIntermediateDirectories: false)
        try Data("{}".utf8).write(to: store.paths.recipes.appending(component: "steam.json"))
        XCTAssertNotNil(try store.entries().first?.issue)
        XCTAssertEqual(try BundledData.shared.document("steam").id, "steam")
        XCTAssertThrowsError(try store.remove("../steam"))
        try store.remove("steam")
        try fm.createSymbolicLink(at: store.paths.recipes.appending(component: "steam.json"), withDestinationURL: drive)
        XCTAssertThrowsError(try store.remove("steam"))
        XCTAssertTrue(fm.fileExists(atPath: drive.path))
    }
}
