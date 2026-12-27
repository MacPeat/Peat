import XCTest
@testable import PeatKit

final class EngineChoiceTests: XCTestCase {
    private func manifest(_ id: String, arch: String = "x86_64", floor: String = "14.0") -> EngineManifest {
        EngineManifest(id: id, displayName: "Build \(id)", arch: arch, minMacOS: floor, components: [:])
    }

    private func installed(_ manifests: EngineManifest...) -> [InstalledEngine] {
        manifests.map { InstalledEngine(manifest: $0, root: URL(fileURLWithPath: "/unused/\($0.id)")) }
    }

    func testProposalIsPerAssignmentAndIncludesAlreadyDownloadedRevisions() throws {
        let catalog = try BundledData.shared
        let previous = try XCTUnwrap(catalog.engines.first { $0.id == "x64-crossover26.3-r9" })
        let latest = catalog.defaultEngine
        let local = installed(previous, latest)
        let menu = EngineMenu(catalog: catalog, visible: catalog.engines, installed: local, currentID: previous.id)
        var settings = BottleSettings(name: "Games", engineID: previous.id)
        let offer = try XCTUnwrap(menu.proposedUpdate(for: settings))
        XCTAssertEqual(offer.id, latest.id)
        XCTAssertTrue(offer.installed)
        settings.engineVersionPinned = true
        XCTAssertNil(menu.proposedUpdate(for: settings))
        settings.engineVersionPinned = false
        XCTAssertEqual(menu.proposedUpdate(for: settings)?.id, latest.id)
        settings.engineID = latest.id
        XCTAssertNil(menu.proposedUpdate(for: settings))
        let current = EngineMenu(catalog: catalog, visible: catalog.engines, installed: local, currentID: latest.id)
        XCTAssertNil(current.proposedUpdate(for: settings))
        XCTAssertEqual(current.exactChoice(for: previous.id)?.id, previous.id)
    }

    func testProposalsRespectVisibilityArchitectureAndLegacyLines() throws {
        let catalog = try BundledData.shared
        let legacy = try XCTUnwrap(catalog.engines.first { $0.id == "arm64-kk-wine11.18-r5" })
        let native = try XCTUnwrap(catalog.engines.first { $0.id == "arm64-wine11.18-r6" })
        let older = try XCTUnwrap(catalog.engines.first { $0.id == "x64-sikarugir10.0_6-r13" })
        func proposal(_ source: EngineManifest, visible: [EngineManifest], missing: Bool = false) -> String? {
            let menu = EngineMenu(catalog: catalog, visible: visible, installed: missing ? [] : installed(source),
                                  currentID: source.id, macOS: "27.0")
            return menu.proposedUpdate(for: BottleSettings(name: "Games", engineID: source.id))?.id
        }
        XCTAssertEqual(proposal(legacy, visible: catalog.engines), "arm64-kk-wine11.18-r6")
        XCTAssertEqual(proposal(native, visible: catalog.engines), "arm64-wine11.18-r7")
        XCTAssertEqual(proposal(older, visible: catalog.engines), "x64-sikarugir10.0_6-r33")
        let standard = catalog.engines.filter { $0.channel == nil }
        XCTAssertEqual(proposal(native, visible: standard), "arm64-wine11.18-r7")
        XCTAssertNil(proposal(legacy, visible: standard))
        XCTAssertNil(proposal(older, visible: catalog.engines, missing: true))
        XCTAssertNil(proposal(manifest("x64-crossover26.3-r0"), visible: catalog.engines))
        var imported = older
        imported.importedFromSettings = true
        XCTAssertNil(proposal(imported, visible: catalog.engines))
        var otherCPU = older
        otherCPU.arch = "arm64"
        XCTAssertNil(proposal(otherCPU, visible: catalog.engines))
    }

    func testFamilyChoicesKeepHistoricalInstallsOutOfSetupAndPreserveAssignments() throws {
        let catalog = try BundledData.shared
        let visible = catalog.engines.filter { EngineChannels.visible($0, beta: false, preview: false, optedIn: []) }
        let older = try XCTUnwrap(visible.first { $0.id == "x64-crossover26.3-r33" })
        let oldDefault = try BundledData.highballOverlayFixture()
        let custom = manifest("custom-build")
        let local = installed(older, oldDefault, custom)
        let menu = EngineMenu(catalog: catalog, visible: visible, installed: local, currentID: older.id, macOS: "27.0")
        XCTAssertEqual(menu.options.map(\.label.name), [
            "CrossOver Wine + Rosetta", "Sikarugir Wine + Rosetta", "MetalSharp Wine + FEX",
            "MetalSharp Wine + Rosetta", "WineHQ Wine + FEX", custom.displayName
        ])
        XCTAssertEqual(menu.current?.id, older.id)
        XCTAssertEqual(menu.currentName, "CrossOver Wine + Rosetta")
        XCTAssertEqual(menu.versionLabel, "CrossOver Wine + Rosetta · r33")
        XCTAssertNil(menu.group(for: older.id))
        XCTAssertEqual(menu.choice(for: older.id)?.id, "x64-crossover26.3-r40")
        let versions = menu.versions(for: older.id)
        XCTAssertEqual(versions.first?.id, "x64-crossover26.3-r40")
        XCTAssertEqual(menu.exactChoice(for: older.id)?.id, older.id)
        XCTAssertTrue(menu.isHistorical(older.id))
        XCTAssertFalse(menu.isHistorical("x64-crossover26.3-r40"))
        XCTAssertTrue(versions.allSatisfy { $0.arch == older.arch && $0.id.hasPrefix("x64-crossover26.3-r") })
        XCTAssertEqual(menu.familyGroup(for: older.id)?.id, "crossover")
        XCTAssertEqual(menu.versions(for: custom.id).map(\.id), [custom.id])
        let hidden = EngineMenu(catalog: catalog, visible: visible.filter { $0.id != older.id },
                                installed: local, currentID: older.id, macOS: "27.0")
        XCTAssertEqual(hidden.current?.id, older.id)
        XCTAssertNil(hidden.exactChoice(for: older.id))
        XCTAssertTrue(try XCTUnwrap(menu.exactChoice(for: "arm64-wine11.18-r7")).requiresNewEnvironment)
        XCTAssertEqual(menu.defaultID, "x64-crossover26.3-r40")
        XCTAssertEqual(menu.choice(for: oldDefault.id)?.id, "x64-sikarugir10.0_6-r33")
        XCTAssertTrue(menu.choice(for: custom.id)?.custom == true)
        let metal = try XCTUnwrap(menu.groups.first { $0.id == "metalsharp" })
        XCTAssertEqual(metal.variants.map(\.arch), ["arm64", "x86_64"])
        for variant in metal.variants {
            XCTAssertTrue(menu.versions(for: variant.id).allSatisfy { $0.arch == variant.arch })
        }
        XCTAssertTrue(metal.preferred(arch: nil)?.requiresNewEnvironment == true)
        XCTAssertFalse(try XCTUnwrap(metal.preferred(arch: menu.current?.arch)).requiresNewEnvironment)
        let preview = EngineMenu(catalog: catalog, visible: catalog.engines, installed: [], macOS: "27.0")
        XCTAssertFalse(catalog.downloadableEngines.contains { $0.id == older.id })
        XCTAssertNil(preview.exactChoice(for: older.id))
        XCTAssertNil(preview.exactChoice(for: oldDefault.id))
        XCTAssertTrue(preview.versions(for: "arm64-wine11.18-r7").count > 1)
        XCTAssertEqual(preview.options.map(\.id), menu.options.filter { !$0.custom }.map(\.id))
        XCTAssertEqual(preview.groups.last?.variants.count, 1)
    }

    func testWineHQWithFEXIsSelectableWithoutPreview() throws {
        let catalog = try BundledData.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let visible = EngineChannels.visibleManifests(in: catalog, defaults: defaults)
        let menu = EngineMenu(catalog: catalog, visible: visible, installed: [], macOS: "27.0")
        let fex = try XCTUnwrap(menu.groups.first { $0.id == "fex" }?.preferred(arch: nil))
        XCTAssertEqual(fex.id, "arm64-wine11.18-r7")
        XCTAssertTrue(fex.selectable)
        XCTAssertFalse(fex.requiresRosetta)
        XCTAssertFalse(fex.requiresNewEnvironment)
        XCTAssertEqual(menu.versions(for: fex.id).map(\.id), [fex.id])
        XCTAssertEqual(menu.defaultID, "x64-crossover26.3-r40")

        var previous = try XCTUnwrap(visible.first { $0.id == fex.id })
        previous.channel = EngineChannels.preview
        previous.displayName = "Wine 11.18 native arm64 (preview) r7"
        previous.components["wine"]?.version = "Wine 11.18 native arm64 (preview)"
        let upgraded = EngineMenu(catalog: catalog, visible: visible, installed: installed(previous),
                                  currentID: fex.id, macOS: "27.0")
        let current = try XCTUnwrap(upgraded.exactChoice(for: fex.id))
        XCTAssertTrue(current.installed)
        XCTAssertNil(current.channel)
        XCTAssertEqual(current.displayName, "WineHQ Wine + FEX · r7")
        XCTAssertEqual(upgraded.versionLabel, "WineHQ Wine + FEX · r7")
        XCTAssertEqual(upgraded.buildLabel, "WineHQ Wine + FEX · Wine 11.18 · FEX 2610 · r7")
        XCTAssertEqual(previous.engineLabel, upgraded.currentLabel)
    }

    func testEngineLabelsDistinguishLegacyLinesAndPreserveCustomNames() throws {
        let catalog = try BundledData.shared
        let legacy = try XCTUnwrap(catalog.engines.first { $0.id == "arm64-kk-wine11.18-r6" })
        let standard = try XCTUnwrap(catalog.engines.first { $0.id == "arm64-wine11.18-r6" })
        XCTAssertEqual(legacy.engineLabel.short, "WineHQ Wine + FEX · KosmicKrisp r6")
        XCTAssertEqual(standard.engineLabel.short, "WineHQ Wine + FEX · r6")
        let single = try XCTUnwrap(catalog.engines.first { $0.id == "x64-metalsharp17.0-r1" })
        var custom = manifest("x64-metalsharp17.0-r999")
        custom.displayName = "My Wine + Custom Translator"
        let menu = EngineMenu(catalog: catalog, visible: [single], installed: installed(custom),
                              currentID: custom.id, macOS: "27.0")
        XCTAssertEqual(menu.options.map(\.label.name), ["MetalSharp Wine + Rosetta", custom.displayName])
        XCTAssertEqual(menu.buildLabel, custom.displayName)
        XCTAssertEqual(custom.engineLabel.short, custom.displayName)
    }

    func testCreationIncludesSameArchitectureCustomAndEveryInstalledRevision() {
        let standard = manifest("x64-test-r10"), old = manifest("x64-test-r2"), custom = manifest("my-custom-build")
        let rows = EngineStore.engineChoices(installed: installed(standard, old, custom), known: [standard], bundledIDs: [standard.id, old.id],
                                            selectedID: standard.id, macOS: "27.0")
        XCTAssertEqual(Set(rows.map(\.id)), [standard.id, old.id, custom.id])
        XCTAssertEqual(rows.first?.id, standard.id)
        XCTAssertTrue(rows.first { $0.id == custom.id }!.custom)
        XCTAssertFalse(rows.first { $0.id == old.id }!.custom)
        XCTAssertTrue(rows.allSatisfy { $0.selectable && !$0.requiresNewEnvironment })
    }

    func testOtherArchitecturesAreSelectableForCreationAndSeparateForSwitching() {
        let intel = manifest("x64-test-r1"), native = manifest("arm64-test-r1", arch: "arm64")
        let have = installed(intel, native)
        let create = EngineStore.engineChoices(installed: have, known: [], selectedID: native.id, macOS: "27.0")
        XCTAssertEqual(create.first?.id, native.id)
        XCTAssertTrue(create.allSatisfy { $0.selectable && !$0.requiresNewEnvironment })
        let edit = EngineStore.engineChoices(installed: have, known: [], currentID: intel.id, macOS: "27.0")
        XCTAssertTrue(edit.first { $0.id == native.id }!.requiresNewEnvironment)
        let reverse = EngineStore.engineChoices(installed: have, known: [], currentID: native.id, macOS: "27.0")
        XCTAssertTrue(reverse.first { $0.id == intel.id }!.requiresNewEnvironment)
    }

    func testRevisionFilterKeepsDraftAndMacOSFlavoursButExcludesUnsupportedDownloads() {
        let old = manifest("x64-test-r2"), latest = manifest("x64-test-r10"), metal = manifest("x64-test-r11", floor: "27.0")
        let future = manifest("x64-test-r12", floor: "28.0")
        let known = [old, latest, metal, future]
        let rows = EngineStore.engineChoices(installed: [], known: known, selectedID: old.id, macOS: "27.0")
        XCTAssertEqual(rows.map(\.id), [old.id, metal.id, latest.id])
        let unpinned = EngineStore.engineChoices(installed: [], known: known, macOS: "27.0")
        XCTAssertEqual(Set(unpinned.map(\.id)), [metal.id, latest.id])
        let expanded = EngineStore.engineChoices(installed: [], known: known, allRevisions: true, macOS: "27.0")
        XCTAssertEqual(Set(expanded.map(\.id)), [old.id, metal.id, latest.id])
    }

    func testUnsupportedInstalledEngineAndMissingAssignmentStayVisible() {
        let current = manifest("x64-current-r1", floor: "28.0"), replacement = manifest("x64-other-r1")
        let unsupported = EngineStore.engineChoices(installed: installed(current), known: [replacement],
                                                   currentID: current.id, macOS: "27.0")
        XCTAssertEqual(unsupported.first?.id, current.id)
        XCTAssertFalse(unsupported.first!.selectable)
        XCTAssertEqual(unsupported.first?.minMacOS, "28.0")
        let missing = EngineStore.engineChoices(installed: installed(replacement), known: [current],
                                               currentID: current.id, macOS: "27.0")
        XCTAssertTrue(missing.first!.missing)
        XCTAssertFalse(missing.first!.selectable)
        let unknown = EngineStore.engineChoices(installed: installed(replacement), known: [], currentID: "gone", macOS: "27.0")
        XCTAssertEqual(unknown.first?.id, "gone")
        XCTAssertTrue(unknown.first!.missing)
        XCTAssertFalse(unknown.first!.selectable)
        XCTAssertFalse(unknown.last!.requiresNewEnvironment, "Preserve the existing unknown-architecture backend policy")
    }

    func testMissingKnownAssignmentRetainsItsArchitectureAndCanBeReinstalled() {
        let current = manifest("arm64-test-r1", arch: "arm64"), other = manifest("x64-test-r1")
        let rows = EngineStore.engineChoices(installed: installed(other), known: [current], currentID: current.id, macOS: "27.0")
        XCTAssertTrue(rows.first!.missing)
        XCTAssertTrue(rows.first!.selectable, "The known manifest can be downloaded again")
        XCTAssertTrue(rows.last!.requiresNewEnvironment)
    }

    func testChannelFilteringCannotBeBypassedByPinningHiddenID() {
        let standard = manifest("x64-test-r1")
        var hidden = manifest("arm64-preview-r1", arch: "arm64"); hidden.channel = EngineChannels.preview
        let bundled = [standard, hidden]
        let visible = bundled.filter { EngineChannels.visible($0, beta: false, preview: false, optedIn: []) }
        let rows = EngineStore.engineChoices(installed: installed(standard), known: visible,
                                            selectedID: hidden.id, macOS: "27.0")
        let pin = rows.first { $0.id == hidden.id }!
        XCTAssertTrue(pin.missing)
        XCTAssertFalse(pin.selectable)
        XCTAssertNil(pin.arch)
    }

    func testInstalledMetadataWinsAndChoicesHaveUniqueStableIDs() {
        var bundled = manifest("x64-test-r1")
        bundled.requires = ["rosetta2"]
        bundled.components["wine"] = EngineManifest.Component(kind: "wine", url: URL(string: "https://example.com/wine.tar.xz")!, sha256: "a", size: 123)
        var local = bundled; local.displayName = "Installed display name"
        let rows = EngineStore.engineChoices(installed: installed(local), known: [bundled, bundled], macOS: "27.0")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].displayName, local.displayName)
        XCTAssertEqual(rows[0].downloadBytes, 123)
        XCTAssertTrue(rows[0].requiresRosetta)
    }
}
