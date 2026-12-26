import SwiftUI
import PeatKit

/// Downloading a build must never switch the engine or renderer assigned to a game.
struct EnginePane: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let missing = state.homeUnavailable {
            ContentUnavailableView(L("Your Peat folder is not connected"), systemImage: "externaldrive.badge.questionmark",
                description: Text(String(format: L("Peat keeps its engines and environments in %@, and that location is not available right now. Connect the drive and relaunch, or go back to the default location on this Mac."), missing.path)))
        } else {
            EngineDownloadsPane()
        }
    }
}

private struct EngineDownloadsPane: View {
    @Environment(AppState.self) private var state
    @State private var removing: InstalledEngine?
    @State private var sizes: [String: String] = [:]

    var body: some View {
        let removable = state.removableEngines
        let menu = state.engineMenu()
        let installed = Dictionary(uniqueKeysWithValues: state.engines.map { ($0.id, $0) })
        let users = Dictionary(grouping: state.bottles, by: \.settings.engineID).mapValues { $0.map(\.name) }
        let builds = wineBuilds(menu: menu)
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(L("Manage downloads here. Choose an engine and renderer in Environments, or set a renderer for one game in Game settings."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                PreferenceSection(title: L("Wine engines")) {
                    ForEach(builds) { manifest in
                        if manifest.id != builds.first?.id { Divider() }
                        WineEngineRow(manifest: manifest, engine: installed[manifest.id], menu: menu,
                                      users: users[manifest.id] ?? [], size: sizes[manifest.id],
                                      removable: removable.contains { $0.id == manifest.id }) {
                            removing = installed[manifest.id]
                        }
                    }
                }
                SharedRendererDownloads(menu: menu)
                EngineManifestSettings()
                if let credits = URL(string: "https://macpeat.github.io/peat-website/docs/credits/#wine-engines") {
                    Link(destination: credits) {
                        Text(L("Engine and renderer credits")).font(.callout).foregroundStyle(PeatTheme.accent)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .task(id: removable.map(\.root)) {
            // Walk unused engines one at a time, away from the main thread.
            sizes = [:]
            for unused in removable {
                let root = unused.root
                let bytes = await Task.detached(priority: .utility) { EngineStore.diskBytes(of: root) }.value
                guard !Task.isCancelled else { return }
                if bytes > 0 {
                    sizes[unused.id] = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                }
            }
        }
        .confirmationDialog(String(format: L("Remove %@?"), removing?.manifest.settingsTitle ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { target in
            Button(L("Remove"), role: .destructive) { state.removeEngine(target.id) }.disabled(state.busy)
            Button(L("Cancel"), role: .cancel) {}
        } message: { target in
            if !AppState.bundledManifests.contains(where: { $0.id == target.id }) {
                Text(L("Keep the original manifest and archives if you want to install this custom engine again."))
            } else {
                Text(String(format: L("No environment uses %@. Peat can download it again if a game needs it."), target.id))
            }
        }
    }

    /// Show each offered CPU build once, then any older or custom builds on disk.
    /// Older downloads remain accessible from the corresponding current build.
    private func wineBuilds(menu: EngineMenu?) -> [EngineManifest] {
        let catalog = Dictionary(uniqueKeysWithValues: AppState.knownManifests.map { ($0.id, $0) })
        let offered = menu?.groups.flatMap(\.variants).compactMap { catalog[$0.id] } ?? []
        let offeredIDs = Set(offered.map(\.id))
        return offered + state.engines.map(\.manifest).filter { !offeredIDs.contains($0.id) }
    }
}

private extension EngineManifest {
    // Older manifests list their components after the name and omit the revision.
    // Keep revisions distinct in the list and the complete name in Details.
    var settingsTitle: String {
        guard let separator = displayName.range(of: " + "),
              let revision = EngineManifest.revision(of: id) else { return displayName }
        return "\(displayName[..<separator.lowerBound]) r\(revision)"
    }
}

private struct WineEngineRow: View {
    @Environment(AppState.self) private var state
    let manifest: EngineManifest
    let engine: InstalledEngine?
    let menu: EngineMenu?
    let users: [String]
    let size: String?
    let removable: Bool
    let remove: () -> Void
    @State private var expanded = false

    private var detail: String {
        if let engine {
            if !engine.isComplete { return L("Some engine files are missing") }
            if users.count == 1 { return String(format: L("Used by the “%@” environment"), users[0]) }
            if !users.isEmpty { return String(format: L("Used by %d environments"), users.count) }
            if let size { return String(format: L("Unused · %@"), size) }
            return L("Unused")
        }
        switch manifest.family {
        case .wine: return L("Renderer versions can be updated separately. Requires Rosetta.")
        case .metalSharp: return L("Includes Mullion, MetalVR, MetalVulkan, DXVK, D3DMetal 4 and WineMetalGL.")
        case .highball: return L("Renderer versions come with this engine.")
        }
    }

    var body: some View {
        let title = state.engineMenu(currentID: manifest.id)?.buildLabel ?? manifest.settingsTitle
        let isDefault = manifest.id == menu?.defaultID
        let custom = !AppState.bundledManifests.contains { $0.id == manifest.id }
        let needsRepair = engine?.isComplete == false
        DownloadRow(title: title, detail: detail, symbol: "shippingbox",
                    badge: isDefault ? L("Default") : (custom ? L("Custom") : nil)) {
            if let menu, menu.group(for: manifest.id) != nil, menu.versions(for: manifest.id).count > 1 {
                EngineVersionMenu(menu: menu, id: manifest.id)
                    .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            }
            if engine != nil {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(L("Details"))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(String(format: L("Details for %@"), title))
                .accessibilityValue(expanded ? L("Expanded") : L("Collapsed"))
            }
        } actions: {
            if engine?.isComplete == true {
                Label(L("Installed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(PeatTheme.success).fixedSize()
            } else {
                DownloadButton(title: title, bytes: manifest.downloadBytes, repair: needsRepair) {
                    if needsRepair { state.reinstallEngine(manifest.id) }
                    else { state.downloadEngine(manifest) }
                }
            }
        }
        if expanded, let engine {
            VStack(alignment: .leading, spacing: 10) {
                EngineDetails(engine: engine, users: users)
                if !needsRepair, engine.ships("d3dmetal") { DirectXSupportRow(engine: engine) }
                if removable {
                    Button(L("Remove…"), role: .destructive, action: remove)
                        .disabled(state.busy)
                        .accessibilityLabel(String(format: L("Remove %@…"), title))
                }
            }
            .padding(.leading, 44).padding(.bottom, 12)
        }
    }
}

private struct EngineDetails: View {
    let engine: InstalledEngine
    let users: [String]

    var body: some View {
        let layers = engine.graphicsModes.filter { engine.canRun($0) }.map(engine.graphicsName)
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow {
                Text(L("Engine ID")).foregroundStyle(.secondary)
                Text(engine.id).monospaced()
            }
            if engine.manifest.settingsTitle != engine.manifest.displayName {
                GridRow {
                    Text(L("Full name")).foregroundStyle(.secondary)
                    Text(engine.manifest.displayName)
                }
            }
            if users.count > 1 {
                GridRow {
                    Text(L("Environments")).foregroundStyle(.secondary)
                    Text(users.formatted(.list(type: .and).locale(Locale(identifier: L10n.currentLanguage.rawValue))))
                }
            }
            GridRow {
                Text(L("Wine build")).foregroundStyle(.secondary)
                Text(engine.displayName)
            }
            if !layers.isEmpty {
                GridRow {
                    Text(L("Graphics layers")).foregroundStyle(.secondary)
                    Text(layers.formatted(.list(type: .and).locale(Locale(identifier: L10n.currentLanguage.rawValue))))
                }
            }
        }
        .font(.callout)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DirectXSupportRow: View {
    @Environment(AppState.self) private var state
    @State private var showLicense = false
    let engine: InstalledEngine

    var body: some View {
        let available = engine.canRun(.d3dmetal)
        HStack(spacing: 14) {
            Image(systemName: "display").font(.title2).foregroundStyle(.secondary)
                .frame(width: 38).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("DirectX 12 support")).fontWeight(.medium)
                Text(available ? L("Games can use Apple’s D3DMetal graphics layer.") : L("Accept Apple’s license to enable D3DMetal for games that need it."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if available {
                Label(L("Available"), systemImage: "checkmark.circle.fill").foregroundStyle(PeatTheme.success).fixedSize()
            } else {
                Button(L("Review license…")) {
                    state.licenseEngine = engine
                    state.loadGPTKLicense()
                    showLicense = true
                }
                .disabled(state.busy)
                .sheet(isPresented: $showLicense) { GPTKLicenseSheet() }
            }
        }
        .padding(.vertical, 11)
    }
}
