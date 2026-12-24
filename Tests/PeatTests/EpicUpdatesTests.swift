import XCTest
import Darwin
@testable import PeatKit

final class EpicUpdatesTests: XCTestCase {
    private var root: URL!
    private var store: EpicStore!
    private var install: URL { root.appending(path: "game") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "epic-updates-\(UUID().uuidString)")
        store = EpicStore(paths: PeatPaths(home: root))
        for dir in [install, store.configDir, store.binary.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try StoreFixture.epicUpdates.install(at: store.binary)
        try records()
        try assets("2")
        let files: [[String: Any]] = [
            ["filename": "game.exe", "file_size": 8192, "install_tags": []],
            ["filename": "data.pak", "file_size": 4096, "install_tags": []],
            ["filename": "german.pak", "file_size": 65536, "install_tags": ["de-DE"]]
        ]
        try JSONSerialization.data(withJSONObject: files).write(to: store.configDir.appending(path: "manifest-files.json"))
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func records(version: String = "1", platform: String = "Windows", path: String? = nil, verify: Bool = false,
                         size: Int64 = 4096, savePath: String? = nil, tags: [String]? = nil) throws {
        var record: [String: Any] = ["app_name": "game", "install_path": path ?? install.path,
                                     "version": version, "platform": platform, "needs_verification": verify, "install_size": size]
        record["save_path"] = savePath
        record["install_tags"] = tags
        try JSONSerialization.data(withJSONObject: ["game": record]).write(to: store.configDir.appending(path: "installed.json"))
    }
    private func assets(_ version: String, platform: String = "Windows", file: String = "assets.json") throws {
        try JSONSerialization.data(withJSONObject: [platform: [["app_name": "game", "build_version": version]]])
            .write(to: store.configDir.appending(path: file))
    }
    private func mode(_ value: String) throws { try value.write(to: root.appending(path: "mode"), atomically: true, encoding: .utf8) }
    private func check(_ platform: String = "Windows") -> EpicUpdateStatus { store.checkForUpdate("game", install: install, platform: platform) }
    private func requests() throws -> [[String]] {
        let file = root.appending(path: "requests.jsonl")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode([String].self, from: Data($0.utf8))
        }
    }

    func testCheckRefreshesAssetsWithoutStartingAnUpdate() throws {
        try assets("1")
        try assets("new-build", file: "server.json")
        XCTAssertEqual(check(), .available(installed: "1", latest: "new-build", canPlayInstalled: true))
        XCTAssertEqual(try requests(), [["list-installed", "--check-updates", "--json"]])
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testCurrentVersionContinuesWithoutAnUpdatePrompt() throws {
        try records(version: "2")
        XCTAssertEqual(check(), .current)
    }

    func testVerboseUpdateCheckDoesNotBlockBeforeReturningVersions() throws {
        try records(version: "2")
        try mode("verbose-check")
        XCTAssertEqual(store.checkForUpdate("game", install: install, platform: "Windows", timeout: 5), .current)
    }

    func testUpdateStartedDuringCheckPreventsPlayingTheInstalledVersion() throws {
        try mode("check-pending")
        XCTAssertEqual(check(), .available(installed: "1", latest: "2", canPlayInstalled: false))
    }

    func testFailedCheckDoesNotOfferPlayIfAnUpdateStartedDuringTheCheck() throws {
        try assets("2", platform: "Mac") // No Windows version to compare.
        try mode("check-pending")
        guard case .unavailable(_, false) = check() else {
            return XCTFail("the installation became unsafe while waiting for Epic")
        }
    }

    func testCurrentLinkedInstallationDoesNotAskForRepair() throws {
        let linked = try linkedInstall()
        try records(version: "2")
        XCTAssertTrue(store.canPlayInstalled("game", install: linked, platform: "Windows"))
        XCTAssertEqual(store.checkForUpdate("game", install: linked, platform: "Windows"), .current)
    }

    func testLinkedInstallationCanFinishAnUpdate() throws {
        let linked = try linkedInstall()
        XCTAssertEqual(store.checkForUpdate("game", install: linked, platform: "Windows"),
                       .available(installed: "1", latest: "2", canPlayInstalled: true))
        try store.updateForLaunch("game", install: linked, platform: "Windows")
        XCTAssertTrue(store.canPlayInstalled("game", install: linked, platform: "Windows"))
        XCTAssertEqual(store.checkForUpdate("game", install: linked, platform: "Windows"), .current)
    }

    private func linkedInstall() throws -> URL {
        let target = root.appending(path: "shared-game")
        try FileManager.default.moveItem(at: install, to: target)
        try FileManager.default.createSymbolicLink(at: install, withDestinationURL: target)
        // Play supplies a directory hint; Legendary only stores the path, without a slash.
        return URL(fileURLWithPath: install.path, isDirectory: true)
    }

    func testLoginFailureDoesNotTrustCachedVersionsAndStillAllowsInstalledGame() throws {
        try records(version: "2")
        try mode("offline")
        guard case .unavailable(_, let canPlay) = check() else { return XCTFail("must not report cached assets as current") }
        XCTAssertTrue(canPlay)
    }

    func testMissingPlatformCannotBeMistakenForCurrent() throws {
        try assets("2", platform: "Mac")
        guard case .unavailable(_, let canPlay) = check() else { return XCTFail("Windows needs a Windows asset") }
        XCTAssertTrue(canPlay)
    }

    func testUpdateCompletesAndClearsPendingState() throws {
        try store.updateForLaunch("game", install: install, platform: "Windows")
        XCTAssertEqual(check(), .current)
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
        let update = try XCTUnwrap(requests().first { $0.first == "update" })
        XCTAssertTrue(update.contains("--update-only"))
        XCTAssertTrue(update.contains("--skip-sdl"))
        XCTAssertTrue(update.contains("--skip-dlcs"))
        XCTAssertEqual(update[update.firstIndex(of: "--platform")! + 1], "Windows")
    }

    func testFailureCannotLaunchPartialFilesAndRetryRepairsThem() throws {
        try mode("fail")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertFalse(store.canPlayInstalled("game", install: install, platform: "Windows"))
        XCTAssertEqual(check(), .available(installed: "1", latest: "2", canPlayInstalled: false))
        try mode("")
        try store.updateForLaunch("game", install: install, platform: "Windows")
        XCTAssertEqual(check(), .current)
        XCTAssertTrue(try requests().last(where: { $0.first == "update" })?.contains("--repair-and-update") == true)
    }

    func testSuccessfulRepairCanReportMissingAndCorruptFilesDuringVerification() throws {
        try records(verify: true)
        try mode("repair-findings")
        try store.updateForLaunch("game", install: install, platform: "Windows")
        XCTAssertEqual(check(), .current)
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testRepairFindingsDoNotHideARealInstallerFailure() throws {
        try records(verify: true)
        try mode("repair-error")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertFalse(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testRepairPreservesFullInstallSizeAndSaveLocation() throws {
        let saves = root.appending(path: "saves").path
        try records(version: "2", verify: true, size: 12288, savePath: saves)
        try mode("repair-findings")
        try store.updateForLaunch("game", install: install, platform: "Windows")
        let record = try XCTUnwrap(store.installedGames().first)
        XCTAssertEqual(record.install_size, 7, "Legendary retains its own size accounting")
        XCTAssertEqual(store.fullInstalledSize("game"), 12288)
        XCTAssertEqual(record.save_path, saves)
    }

    func testUpdateRecordsFullSelectedSizeRatherThanPatchPayload() throws {
        try records(size: 4096)
        try store.updateForLaunch("game", install: install, platform: "Windows")
        let record = try XCTUnwrap(store.installedGames().first)
        XCTAssertEqual(record.version, "2")
        XCTAssertEqual(record.install_size, 7, "Peat must not rewrite Legendary's patch-size record")
        XCTAssertEqual(store.fullInstalledSize("game"), 12288, "include unchanged files, exclude unselected language packs")
        XCTAssertEqual(store.installedSize(for: record), 12288)
        XCTAssertEqual(try Data(contentsOf: store.configDir.appending(path: "installed.json")),
                       try Data(contentsOf: root.appending(path: "legendary-installed.json")),
                       "Legendary's complete file must remain byte-for-byte unchanged after the update")
        XCTAssertEqual(EpicStore(paths: PeatPaths(home: root)).fullInstalledSize("game"), 12288,
                       "the display size survives reopening Peat")
    }

    func testLinkedGameMeasuresOnlyItsOwnFilesWithoutAFullManifest() throws {
        let linked = try linkedInstall()
        let folder = linked.resolvingSymlinksInPath()
        let content = folder.appending(path: "Content")
        let documents = root.appending(path: "Documents")
        for dir in [content, documents] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data(count: 80_000).write(to: content.appending(path: "game.pak"))
        try Data(count: 900_000).write(to: documents.appending(path: "unrelated.bin"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "Documents"), withDestinationURL: documents)
        let expected = try XCTUnwrap(DiskUsage.bytes(at: content))
        XCTAssertGreaterThan(expected, 0)
        for size: Int64 in [0, 7] {
            try records(size: size)
            let record = try XCTUnwrap(store.localInstalledGames()["game"])
            XCTAssertEqual(store.installedSize(for: record), expected)
        }
        XCTAssertTrue(try requests().isEmpty, "Measuring an imported game works offline without starting Legendary")
    }

    func testSizeFollowsAnUpdateOrPlatformSwitchInTheSameFolder() throws {
        try store.updateForLaunch("game", install: install, platform: "Windows")
        let windows = try XCTUnwrap(store.localInstalledGames()["game"])
        XCTAssertEqual(store.installedSize(for: windows), 12288)
        try Data(count: 80_000).write(to: install.appending(path: "game.pak"))
        let measured = try XCTUnwrap(DiskUsage.bytes(at: install))
        try records(version: "3", size: 7, tags: [""])
        let updated = try XCTUnwrap(store.localInstalledGames()["game"])
        XCTAssertEqual(store.installedSize(for: updated), measured)
        try records(version: "2", platform: "Mac", size: 7, tags: [""])
        let mac = try XCTUnwrap(store.localInstalledGames()["game"])
        XCTAssertEqual(store.installedSize(for: mac), measured)
        try FileManager.default.removeItem(at: install)
        XCTAssertNil(store.installedSize(for: windows), "A stale cache cannot size a removed game")
        XCTAssertNil(store.installedSize(for: mac), "A patch is not the installed size")
    }

    func testCachedSizeCannotFollowAnotherInstallationOrSelection() throws {
        try store.updateForLaunch("game", install: install, platform: "Windows")
        XCTAssertEqual(store.fullInstalledSize("game"), 12288)
        try records(version: "3", tags: [""])
        XCTAssertNil(store.fullInstalledSize("game"))
        try records(version: "2", platform: "Mac", tags: [""])
        XCTAssertNil(store.fullInstalledSize("game"))
        try records(version: "2", path: root.appending(path: "moved-game").path, tags: [""])
        XCTAssertNil(store.fullInstalledSize("game"))
        try records(version: "2", tags: ["", "de-DE"])
        XCTAssertNil(store.fullInstalledSize("game"))
        try records(version: "2", tags: [""])
        XCTAssertEqual(store.fullInstalledSize("game"), 12288)
        try FileManager.default.removeItem(at: store.configDir.appending(path: "installed.json"))
        XCTAssertNil(store.fullInstalledSize("game"))
    }

    func testFailedSizeLookupDoesNotTurnACompletedUpdateIntoARepair() throws {
        try mode("size-error")
        try store.updateForLaunch("game", install: install, platform: "Windows")
        XCTAssertEqual(check(), .current)
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
        XCTAssertNil(store.fullInstalledSize("game"))
    }

    func testFailedSizeCacheWriteDoesNotTurnACompletedUpdateIntoARepair() throws {
        try Data().write(to: root.appending(path: "epic-install-sizes"))
        try store.updateForLaunch("game", install: install, platform: "Windows")
        XCTAssertEqual(check(), .current)
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
        XCTAssertNil(store.fullInstalledSize("game"))
    }

    func testMacLaunchResolvesTheRecordedFolderWithoutALibraryCacheEntry() throws {
        try records(platform: "Mac")
        XCTAssertEqual(try store.macInstallForLaunch("game")?.path, install.path)
        XCTAssertEqual(try store.macLaunchInfo("game").executable.path,
                       root.appending(path: "Fallback.app/Contents/MacOS/game").path)
    }

    func testMacLaunchFallsBackToLegendaryWithoutARecordedFolder() throws {
        try records(platform: "Mac", path: root.appending(path: "old-location").path)
        XCTAssertNil(try store.macInstallForLaunch("game"))
        let info = try store.macLaunchInfo("game", offline: true)
        XCTAssertEqual(info.executable.path, root.appending(path: "Fallback.app/Contents/MacOS/game").path)
        XCTAssertTrue(try XCTUnwrap(requests().last).contains("--offline"))
        try FileManager.default.removeItem(at: store.configDir.appending(path: "installed.json"))
        XCTAssertNil(try store.macInstallForLaunch("game"))
        XCTAssertNoThrow(try store.macLaunchInfo("game"))
    }

    func testMacFallbackCannotBypassVerificationOrAnUnreadableRecord() throws {
        try records(platform: "Mac", path: root.appending(path: "old-location").path, verify: true)
        XCTAssertNil(try store.macInstallForLaunch("game"))
        XCTAssertThrowsError(try store.macLaunchInfo("game"))
        try records(platform: "Windows")
        XCTAssertThrowsError(try store.macLaunchInfo("game"))
        try Data("invalid".utf8).write(to: store.configDir.appending(path: "installed.json"))
        XCTAssertThrowsError(try store.macInstallForLaunch("game"))
        XCTAssertThrowsError(try store.macLaunchInfo("game"))
        XCTAssertTrue(try requests().isEmpty)
    }

    func testMacFallbackCannotBypassAPendingUpdateEvenWithoutARecord() throws {
        try records(platform: "Mac")
        try mode("fail")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Mac"))
        try FileManager.default.removeItem(at: store.configDir.appending(path: "installed.json"))
        XCTAssertThrowsError(try store.macLaunchInfo("game"))
        XCTAssertFalse(try requests().contains { $0.first == "launch" })
    }

    func testMacFallbackCannotBypassAnUpdateLock() throws {
        try records(platform: "Mac")
        let folder = store.configDir.appending(path: "highball-updates")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.appending(path: "game.json.lock").path, O_RDWR | O_CREAT, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else { return }
        defer { flock(fd, LOCK_UN); close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        XCTAssertThrowsError(try store.macLaunchInfo("game"))
        XCTAssertTrue(try requests().isEmpty)
    }

    func testMacLaunchRechecksPendingStateAfterFetchingLaunchParameters() throws {
        try records(platform: "Mac")
        try mode("launch-pending")
        XCTAssertThrowsError(try store.macLaunchInfo("game"))
        XCTAssertEqual(try requests().map { $0.first }, ["launch"])
    }

    func testProgressAndFindingsCannotHideALaterErrorInTheSameChunk() {
        let finding = "\rVerification progress: 10/100\r[cli] ERROR: File is missing: \"file\""
        XCTAssertNil(EpicStore.updateFailure(finding, repairing: true))
        XCTAssertNotNil(EpicStore.updateFailure(finding, repairing: false))
        XCTAssertNotNil(EpicStore.updateFailure(finding + "\r[DLWorker] ERROR: Download failed", repairing: true))
    }

    func testOfflineCheckNeverStartsLegendaryAndKeepsRepairSafety() throws {
        guard case .unavailable(_, true) = store.checkForUpdate("game", install: install, platform: "Windows", online: false) else {
            return XCTFail("offline must allow the intact installed game")
        }
        try records(verify: true)
        guard case .unavailable(_, false) = store.checkForUpdate("game", install: install, platform: "Windows", online: false) else {
            return XCTFail("offline cannot make a partial installation playable")
        }
        XCTAssertTrue(try requests().isEmpty)
    }

    func testHungUpdateCheckTimesOutAndLeavesInstalledGamePlayable() throws {
        try mode("wait-check")
        let start = Date()
        let status = store.checkForUpdate("game", install: install, platform: "Windows", timeout: 0.15)
        guard case .unavailable(let reason, true) = status else { return XCTFail("timeout must offer the intact installed game") }
        XCTAssertTrue(reason.contains("timed out"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testSkipStopsAnInFlightCheckWithoutStartingAnUpdate() async throws {
        try mode("wait-check")
        let control = LegendaryControl(grace: 0.1)
        defer { control.stop() }
        let store = try XCTUnwrap(store), install = install
        let task = Task.detached { store.checkForUpdate("game", install: install, platform: "Windows", control: control) }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appending(path: "check-started").path) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        control.stop()
        let status = await task.value
        XCTAssertTrue(status.canPlayInstalled)
        XCTAssertFalse(try requests().contains { $0.first == "update" })
    }

    func testZeroExitWithoutUpdatingIsNotSuccess() throws {
        try mode("noop")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertFalse(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testRepairCannotClearPendingMarkerWithoutACompletionReceipt() throws {
        try records(version: "2")
        try mode("fail")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        try mode("noop")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertFalse(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testLockRefusalDoesNotMarkUntouchedFilesAsPartial() throws {
        try mode("locked")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertTrue(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }

    func testAnotherInstallationOrPlatformIsNeverUpdated() throws {
        try records(path: root.appending(path: "another-game").path)
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertTrue(try requests().isEmpty)
        try records(platform: "Mac")
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"))
        XCTAssertTrue(try requests().isEmpty)
    }

    func testMacUpdatesKeepTheirPlatform() throws {
        try records(platform: "Mac")
        try assets("mac-2", platform: "Mac")
        try store.updateForLaunch("game", install: install, platform: "Mac")
        XCTAssertEqual(check("Mac"), .current)
        let args = try XCTUnwrap(requests().first { $0.first == "update" })
        XCTAssertEqual(args[args.firstIndex(of: "--platform")! + 1], "Mac")
    }

    func testStopEndsDownloaderAndKeepsPartialInstallBlocked() async throws {
        try mode("wait")
        let control = LegendaryControl(grace: 0.1)
        defer { control.stop() }
        let store = try XCTUnwrap(store), install = install
        let task = Task.detached { try store.updateForLaunch("game", install: install, platform: "Windows", control: control) }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appending(path: "started").path) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertThrowsError(try store.updateForLaunch("game", install: install, platform: "Windows"), "a second Peat must not replace the first update's marker")
        XCTAssertFalse(store.canPlayInstalled("game", install: install, platform: "Windows"))
        control.stop()
        do { try await task.value; XCTFail("stopped update must not succeed") } catch {}
        XCTAssertFalse(store.canPlayInstalled("game", install: install, platform: "Windows"))
    }
}
