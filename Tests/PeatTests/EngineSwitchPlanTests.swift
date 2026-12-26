import XCTest
@testable import PeatKit

/// The steps the engine switch page lists (highball#254).
final class EngineSwitchPlanTests: XCTestCase {
    func testAnInstalledEngineOfTheSameWineSkipsTheDownloadAndTheWindowsSetup() {
        XCTAssertEqual(EngineSwitchPlan(engineInstalled: true, refreshesWindows: false).steps, [.stopPrograms, .done])
    }

    func testANewWineBuildToDownloadListsEveryStep() {
        XCTAssertEqual(EngineSwitchPlan(engineInstalled: false, refreshesWindows: true).steps, [.download, .stopPrograms, .windowsSetup, .done])
    }

    func testReviewDistinguishesSupportLibrariesFromWineAndRendererDownloads() throws {
        let catalog = try BundledData.shared
        let old = try XCTUnwrap(catalog.engines.first { $0.id == "x64-crossover26.3-r38" })
        let middle = try XCTUnwrap(catalog.engines.first { $0.id == "x64-crossover26.3-r39" })
        let current = try XCTUnwrap(catalog.engines.first { $0.id == "x64-crossover26.3-r40" })
        let support = EngineSwitchPlan.changedComponents(from: old, to: middle)
        XCTAssertTrue(support.contains("runtime"))
        XCTAssertFalse(support.contains("wine"))
        XCTAssertEqual(EngineSwitchPlan.changedComponents(from: middle, to: current), ["wine"])
        let pinned = ["dxmt": "dxmt-a444716"]
        let setup = current.setupRenderers(in: catalog.rendererPackages, pins: pinned)
        XCTAssertEqual(setup.filter { $0.mode == .dxmt }.map(\.id), ["dxmt-a444716"])
        XCTAssertEqual(EngineSwitchPlan(engineInstalled: true, refreshesWindows: false, downloadsRenderers: true).steps,
                       [.downloadRenderers, .stopPrograms, .done])
    }
}
