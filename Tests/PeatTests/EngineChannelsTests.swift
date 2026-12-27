import XCTest
@testable import PeatKit

/// The gate in front of engine lines that ship hidden. A wrong answer here would either hand a
/// preview engine to every player or hide it from the people testing it.
final class EngineChannelsTests: XCTestCase {
    private func manifest(id: String, channel: String?, minMacOS: String = "26.5") throws -> EngineManifest {
        var json: [String: Any] = ["id": id, "displayName": id, "arch": "arm64", "minMacOS": minMacOS, "components": [String: Any]()]
        if let channel { json["channel"] = channel }
        return try JSONDecoder().decode(EngineManifest.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testNoChannelIsForEveryone() {
        XCTAssertTrue(EngineChannels.visible(channel: nil, beta: false, preview: false))
    }

    func testBetaNeedsBetaBuildsOrThePreviewKey() {
        XCTAssertFalse(EngineChannels.visible(channel: "beta", beta: false, preview: false))
        XCTAssertTrue(EngineChannels.visible(channel: "beta", beta: true, preview: false))
        XCTAssertTrue(EngineChannels.visible(channel: "beta", beta: false, preview: true))
    }

    func testPreviewNeedsThePreviewKeyEvenWithBetaBuilds() {
        XCTAssertFalse(EngineChannels.visible(channel: "preview", beta: true, preview: false))
        XCTAssertTrue(EngineChannels.visible(channel: "preview", beta: false, preview: true))
    }

    func testAnUnknownChannelStaysHidden() {
        XCTAssertFalse(EngineChannels.visible(channel: "previw", beta: true, preview: false))
        XCTAssertTrue(EngineChannels.visible(channel: "previw", beta: false, preview: true))
    }

    func testARecipePinnedToAHiddenEngineIsHiddenAndOthersAreNot() throws {
        let bundled = [try manifest(id: "arm64-line-r1", channel: "preview"), try manifest(id: "x64-line-r9", channel: nil)]
        XCTAssertTrue(EngineChannels.hidesPin("arm64-line-r1", bundled: bundled, beta: true, preview: false))
        XCTAssertFalse(EngineChannels.hidesPin("arm64-line-r1", bundled: bundled, beta: false, preview: true))
        XCTAssertFalse(EngineChannels.hidesPin("x64-line-r9", bundled: bundled, beta: false, preview: false))
        XCTAssertFalse(EngineChannels.hidesPin(nil, bundled: bundled, beta: false, preview: false))
        // A pin no bundled manifest carries keeps its own answer (Play asks for a Peat update).
        XCTAssertFalse(EngineChannels.hidesPin("x64-line-r10", bundled: bundled, beta: false, preview: false))
    }

    func testAPreviewEngineTakenForAGameIsSeenAndNoOtherIs() throws {
        let line = try manifest(id: "arm64-line-r1", channel: "preview")
        let other = try manifest(id: "arm64-other-r2", channel: "preview")
        let betaLine = try manifest(id: "x64-beta-r1", channel: "beta")
        XCTAssertTrue(EngineChannels.visible(line, beta: false, preview: false, optedIn: ["arm64-line-r1"]))
        XCTAssertFalse(EngineChannels.visible(other, beta: false, preview: false, optedIn: ["arm64-line-r1"]))
        // An opt-in reaches preview engines only: a beta line stays with beta builds.
        XCTAssertFalse(EngineChannels.visible(betaLine, beta: false, preview: false, optedIn: ["x64-beta-r1"]))
        XCTAssertFalse(EngineChannels.hidesPin("arm64-line-r1", bundled: [line], beta: false, preview: false, optedIn: ["arm64-line-r1"]))
        XCTAssertTrue(EngineChannels.hidesPin("arm64-line-r1", bundled: [line], beta: false, preview: false, optedIn: []))
    }

    func testAPreviewOptInAlsoShowsTheLaterRevisionsOfItsLine() throws {
        let r3 = try manifest(id: "arm64-line-r3", channel: "preview")
        let r4 = try manifest(id: "arm64-line-r4", channel: "preview")
        let r5 = try manifest(id: "arm64-line-r5", channel: "preview")
        let other = try manifest(id: "arm64-other-r5", channel: "preview")
        let opted: Set<String> = ["arm64-line-r4"]
        XCTAssertTrue(EngineChannels.visible(r5, beta: false, preview: false, optedIn: opted), "the revision after the one taken")
        XCTAssertTrue(EngineChannels.visible(r4, beta: false, preview: false, optedIn: opted))
        XCTAssertFalse(EngineChannels.visible(r3, beta: false, preview: false, optedIn: opted), "not the ones before it")
        XCTAssertFalse(EngineChannels.visible(other, beta: false, preview: false, optedIn: opted), "not another line")
        XCTAssertFalse(EngineChannels.hidesPin("arm64-line-r5", bundled: [r4, r5], beta: false, preview: false, optedIn: opted))
    }

    func testPlayOffersAHiddenPreviewPinAndNothingElse() throws {
        let bundled = [try manifest(id: "arm64-line-r1", channel: "preview"), try manifest(id: "x64-line-r9", channel: nil),
                       try manifest(id: "x64-beta-r1", channel: "beta")]
        XCTAssertEqual(EngineChannels.previewToOffer(pin: "arm64-line-r1", bundled: bundled, beta: false, preview: false, optedIn: [])?.id,
                       "arm64-line-r1")
        // Seen already (the key, or taken once for a game): the usual engine ask takes over.
        XCTAssertNil(EngineChannels.previewToOffer(pin: "arm64-line-r1", bundled: bundled, beta: false, preview: true, optedIn: []))
        XCTAssertNil(EngineChannels.previewToOffer(pin: "arm64-line-r1", bundled: bundled, beta: false, preview: false,
                                                   optedIn: ["arm64-line-r1"]))
        XCTAssertNil(EngineChannels.previewToOffer(pin: "x64-line-r9", bundled: bundled, beta: false, preview: false, optedIn: []))
        XCTAssertNil(EngineChannels.previewToOffer(pin: "x64-beta-r1", bundled: bundled, beta: false, preview: false, optedIn: []))
        XCTAssertNil(EngineChannels.previewToOffer(pin: "x64-line-r10", bundled: bundled, beta: false, preview: false, optedIn: []))
        XCTAssertNil(EngineChannels.previewToOffer(pin: nil, bundled: bundled, beta: false, preview: false, optedIn: []))
    }

    func testStandardWineHQWithFEXResolvesPreviewPinWithoutOptingIn() throws {
        let catalog = try BundledData.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let old = try XCTUnwrap(catalog.engines.first { $0.id == "arm64-wine11.18-r6" })
        let standard = try XCTUnwrap(catalog.engines.first { $0.id == "arm64-wine11.18-r7" })
        let game = try recipe(engine: old.id)
        let known = EngineChannels.visibleManifests(in: catalog, defaults: defaults, forRecipes: true)
        XCTAssertFalse(EngineChannels.hidesPin(game.engine, bundled: catalog.engines, beta: false, preview: false))
        XCTAssertNil(EngineChannels.previewToOffer(pin: game.engine, bundled: catalog.engines,
                                                   beta: false, preview: false, optedIn: []))
        XCTAssertNil(game.engineUnknown(current: catalog.defaultEngine, known: known))
        XCTAssertEqual(game.engineToOffer(current: catalog.defaultEngine, known: known)?.id, standard.id)
        XCTAssertNil(game.engineToOffer(current: old, known: known))
        XCTAssertNil(game.engineToOffer(current: standard, known: known))
        XCTAssertFalse(known.contains { $0.id == "arm64-kk-wine11.18-r6" })
        XCTAssertNil(defaults.stringArray(forKey: EngineChannels.optInDefaultsKey))
        let visible = EngineChannels.visibleManifests(in: catalog, defaults: defaults)
        XCTAssertFalse(visible.contains { $0.id == old.id })
    }

    func testPreviewStillRequiresConsentWithoutCompatibleStandardSuccessor() throws {
        let pin = try manifest(id: "arm64-line-r2", channel: "preview")
        var incomplete = try manifest(id: "arm64-line-r3", channel: nil)
        var needsWine = pin
        needsWine.components["wine"] = .init(kind: "wine", url: URL(fileURLWithPath: "/unused"), sha256: "a", size: 1)
        func offered(_ pin: EngineManifest, _ candidate: EngineManifest) -> String? {
            EngineChannels.previewToOffer(pin: pin.id, bundled: [pin, candidate], beta: false,
                                          preview: false, optedIn: [])?.id
        }
        XCTAssertEqual(offered(needsWine, incomplete), pin.id)
        XCTAssertEqual(offered(pin, try manifest(id: "arm64-line-r1", channel: nil)), pin.id)
        XCTAssertEqual(offered(pin, try manifest(id: "arm64-line-r3", channel: nil, minMacOS: "99.0")), pin.id)
        incomplete.arch = "x86_64"
        XCTAssertEqual(offered(pin, incomplete), pin.id)
    }

    private func recipe(engine: String) throws -> Recipe {
        let json = "{\"id\": \"game\", \"kind\": \"game\", \"title\": \"Game\", \"steps\": [], \"engine\": \"\(engine)\"}"
        return try JSONDecoder().decode(Recipe.self, from: Data(json.utf8))
    }

    /// Forza Horizon 6's route moved from arm64-kk r1 to r2 (2026-11-01): an environment on the route is offered the new
    /// revision the way one on a pinned preview recipe is, and one on the recipe's other route is not.
    func testAnEnvironmentOnARouteIsOfferedItsNewerRevision() throws {
        let r1 = try manifest(id: "arm64-line-r1", channel: "preview")
        let r2 = try manifest(id: "arm64-line-r2", channel: "preview")
        let x64 = try manifest(id: "x64-line-r18", channel: nil)
        let json = #"""
        {"id":"game","kind":"game","title":"Game","renderer":"d3dmetal","engine":"x64-line-r18",
         "steps":[{"type":"environment","name":"OLD","value":"1"}],
         "previewRoute":{"engine":"arm64-line-r2","renderer":"vkd3d",
           "steps":[{"type":"environment","name":"NEW","value":"1"}]}}
        """#
        let game = try JSONDecoder().decode(Recipe.self, from: Data(json.utf8))
        let route = game.routed(onEngine: r1.id)
        XCTAssertTrue(route.isPreviewRoute)
        XCTAssertFalse(route.isOptIn, "Play's move ask skips opt-in recipes")
        XCTAssertEqual(route.previewRevisionToOffer(current: r1, known: [r1, r2, x64], macOS: "27.0")?.id, "arm64-line-r2")
        XCTAssertNil(game.routed(onEngine: r2.id).previewRevisionToOffer(current: r2, known: [r1, r2, x64], macOS: "27.0"))
        XCTAssertNil(game.routed(onEngine: x64.id).previewRevisionToOffer(current: x64, known: [r1, r2, x64], macOS: "27.0"))
    }

    /// Microsoft Flight Simulator 2024 set up on r3 while its recipe now pins r5 (2026-10-19): the environment runs the
    /// line already, so Play offers the move rather than the preview ask or a launch on r3.
    func testAnEnvironmentOnAnEarlierPreviewRevisionIsOfferedThePinnedOne() throws {
        let r3 = try manifest(id: "arm64-line-r3", channel: "preview")
        let r5 = try manifest(id: "arm64-line-r5", channel: "preview")
        let otherLine = try manifest(id: "arm64-other-r5", channel: "preview")
        let x64 = try manifest(id: "x64-line-r21", channel: nil)
        let x64Later = try manifest(id: "x64-line-r24", channel: nil)
        XCTAssertTrue(EngineChannels.runsLine(current: r3, of: r5))
        XCTAssertFalse(EngineChannels.runsLine(current: r3, of: otherLine))
        XCTAssertFalse(EngineChannels.runsLine(current: x64, of: r5))

        let game = try recipe(engine: "arm64-line-r5")
        XCTAssertEqual(game.previewRevisionToOffer(current: r3, known: [r3, r5], macOS: "27.0")?.id, "arm64-line-r5")
        XCTAssertNil(game.previewRevisionToOffer(current: r5, known: [r3, r5], macOS: "27.0"), "already on it")
        XCTAssertNil(game.previewRevisionToOffer(current: r3, known: [r3], macOS: "27.0"), "a revision this install does not see")
        XCTAssertNil(game.previewRevisionToOffer(current: otherLine, known: [otherLine, r5], macOS: "27.0"), "another line")
        // The line decides, not the channel the installed copy of the current engine's manifest carries.
        let r3Installed = try manifest(id: "arm64-line-r3", channel: nil)
        XCTAssertTrue(EngineChannels.runsLine(current: r3Installed, of: r5))
        XCTAssertEqual(game.previewRevisionToOffer(current: r3Installed, known: [r3, r5], macOS: "27.0")?.id, "arm64-line-r5")
        // A Wine 10 or Wine 11 environment never moves on its own, whatever its recipe pins.
        XCTAssertNil(try recipe(engine: "x64-line-r24").previewRevisionToOffer(current: x64, known: [x64, x64Later], macOS: "27.0"))
    }

    /// The arm64 line needs macOS 26.5 and the D3DMetal 4 revisions macOS 27. On an older macOS Play says so before any
    /// question or download, instead of offering an engine that cannot start there (2026-10-19).
    func testARecipeWhoseEngineNeedsANewerMacOSSaysWhichOne() throws {
        let r5 = try manifest(id: "arm64-line-r5", channel: "preview", minMacOS: "26.5")
        let game = try recipe(engine: "arm64-line-r5")
        XCTAssertEqual(game.engineMacOSFloor(bundled: [r5], macOS: "26.4.1"), "26.5")
        XCTAssertEqual(game.engineMacOSFloor(bundled: [r5], macOS: "15.7"), "26.5")
        XCTAssertNil(game.engineMacOSFloor(bundled: [r5], macOS: "26.5"))
        XCTAssertNil(game.engineMacOSFloor(bundled: [r5], macOS: "27.0.0"))
        let d3dmetal4 = try manifest(id: "x64-line-r18", channel: nil, minMacOS: "27.0")
        let d3dmetal4Later = try manifest(id: "x64-line-r24", channel: nil, minMacOS: "27.0")
        XCTAssertEqual(try recipe(engine: "x64-line-r18").engineMacOSFloor(bundled: [d3dmetal4, d3dmetal4Later], macOS: "26.6"), "27.0")
        XCTAssertNil(try recipe(engine: "x64-line-r18").engineMacOSFloor(bundled: [d3dmetal4, d3dmetal4Later], macOS: "27.0"))
        // A later revision that runs here is enough.
        let r6 = try manifest(id: "arm64-line-r6", channel: "preview", minMacOS: "26.0")
        XCTAssertNil(game.engineMacOSFloor(bundled: [r5, r6], macOS: "26.4"))
        // A pin the app does not ship keeps its own answer (engineUnknown), and no pin needs nothing.
        XCTAssertNil(try recipe(engine: "arm64-line-r9").engineMacOSFloor(bundled: [r5], macOS: "15.0"))
    }

    /// Peat's historical Wine 11 r37 lacks the D3DMetal 4 component that r36 included.
    /// A modular engine can supply the same component through its standard renderer package.
    func testTheMacOSAskGoesByWhatTheEnvironmentsEngineCarries() throws {
        let bundled = try BundledData.shared.engines
        func engine(_ id: String) throws -> EngineManifest {
            try XCTUnwrap(bundled.first { $0.id == id })
        }
        let r35 = try engine("x64-crossover26.3-r35")
        let r36 = try engine("x64-crossover26.3-r36")
        let r37 = try engine("x64-crossover26.3-r37")
        let modular = try engine("x64-crossover26.3-r39")
        let otherLine = try engine("x64-sikarugir10.0_6-r30")
        let game = try recipe(engine: r36.id)
        for current in [r37, r35, otherLine] {
            XCTAssertEqual(game.macOSAsk(current: current, bundled: bundled, macOS: "26.6.2"), "27.0", "\(current.id) lacks D3DMetal 4")
            XCTAssertNil(game.macOSAsk(current: current, bundled: bundled, macOS: "27.0"), "\(current.id) on macOS 27 goes to the engine ask")
        }
        XCTAssertTrue(EngineManifest.isAtOrAfter(current: r37.id, wanted: r36.id), "the revision number alone said r37 was on r36")
        XCTAssertEqual(game.macOSAsk(current: nil, bundled: bundled, macOS: "26.6.2"), "27.0", "an engine that is not installed asks")
        XCTAssertNil(game.macOSAsk(current: r36, bundled: bundled, macOS: "26.6.2"), "an environment on the pin plays as it is")
        XCTAssertTrue(EngineManifest.satisfies(current: modular, wanted: r36))
        XCTAssertNil(game.macOSAsk(current: modular, bundled: bundled, macOS: "26.6.2"))
        // A pin that runs on this macOS never asks, whatever the environment runs.
        XCTAssertNil(try recipe(engine: r35.id).macOSAsk(current: otherLine, bundled: bundled, macOS: "26.6.2"))
        // Forza Horizon 6's kind of pin, an earlier D3DMetal 4 revision: r37 does not carry it either.
        let d3dmetal4 = try manifest(id: "x64-line-r18", channel: nil, minMacOS: "27.0")
        var later = try manifest(id: "x64-line-r37", channel: nil, minMacOS: "14.0")
        later.components = [:]
        var withD3DMetal = d3dmetal4
        withD3DMetal.components = r36.components
        XCTAssertEqual(try recipe(engine: "x64-line-r18").macOSAsk(current: later, bundled: [withD3DMetal, later], macOS: "26.0"), "27.0")
    }

    func testEveryEngineThePlayersHaveTodayHasNoChannel() throws {
        for m in try BundledData.shared.engines {
            if m.isNativeARM64 { continue }
            XCTAssertNil(m.channel, "\(m.id) is an Intel engine players already have; a channel would hide it from them")
        }
    }
}
