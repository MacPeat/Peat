import PeatKit
import SwiftUI

/// Available before the first engine is installed. Downloading a package
/// never changes an existing environment's engine or graphics selection.
struct EngineDownloads: View {
    @Environment(AppState.self) private var state
    let updateID: String?

    var body: some View {
        let releases = ((try? BundledData.shared.rendererPackages) ?? [])
            .sorted { $0.isStandard && !$1.isStandard }
        let profiles = Dictionary(uniqueKeysWithValues: AppState.knownManifests.map { ($0.id, $0) })
        let groups = state.engineMenu()?.groups.filter { group in
            group.variants.contains { variant in
                profiles[variant.id].map { $0.family != .highball } == true
            }
        } ?? []
        // The installed list above owns updates and repairs of the default.
        // Keep every family for renderer compatibility, even after downloading it.
        let installed = Set(state.engines.filter { profiles[$0.id] != nil && $0.isComplete }.map(\.id))
        let available = groups.filter { group in
            group.variants.contains { $0.id != updateID && !installed.contains($0.id) }
        }
        if !available.isEmpty {
            PreferenceSection(title: L("Available Wine engines"),
                              subtitle: L("Choose a downloaded engine when you create or edit an environment.")) {
                ForEach(available) { group in
                    if group.id != available.first?.id { Divider() }
                    EngineDownloadRow(group: group, profiles: profiles, installed: installed)
                }
            }
        }
        PreferenceSection(title: L("Shared renderers"),
                          subtitle: L("Download once for compatible Wine environments. MetalSharp Wine uses its built-in backends.")) {
            ForEach(releases) { package in
                if package.id != releases.first?.id { Divider() }
                let hosts = groups.filter { group in
                    group.variants.contains { choice in
                        profiles[choice.id]?.compatibleRenderers(in: [package]).isEmpty == false
                    }
                }
                let names = hosts.map(\.name).formatted(.list(type: .and))
                let detail = switch package.mode {
                case .vkd3d: L("VKD3D-Proton and DXVK • Experimental")
                case .mullion: L("Direct3D 10–12 on Metal • Experimental")
                case .winemetalgl: L("OpenGL on Metal • Experimental")
                default: package.isStandard ? L("Standard") : L("Optional")
                }
                DownloadRow(title: package.displayName, detail: names.isEmpty ? detail : "\(detail) · \(names)",
                            symbol: "square.3.layers.3d", bytes: package.downloadBytes,
                            installed: state.installedRendererIDs.contains(package.id)) {
                    state.downloadRenderer(package)
                }
            }
        }
        Text(L("New Wine environments download the standard graphics packages they need. Choose a graphics mode in the environment or override it for one game."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct EngineDownloadRow: View {
    @Environment(AppState.self) private var state
    let group: EngineMenu.Group
    let profiles: [String: EngineManifest]
    let installed: Set<String>
    @State private var selectedID: String?

    var body: some View {
        if let choice = group.variants.first(where: { $0.id == selectedID })
            ?? group.variants.first(where: { !installed.contains($0.id) }),
           let manifest = profiles[choice.id] {
            let integrated = manifest.family == .metalSharp
            VStack(alignment: .leading, spacing: 0) {
                DownloadRow(title: [group.name, group.version].compactMap { $0 }.joined(separator: " · "),
                            detail: integrated
                                ? L("Includes Mullion, MetalVulkan, DXVK, D3DMetal 4 and WineMetalGL.")
                                : L("Uses shared renderers. Requires Rosetta."),
                            symbol: integrated ? "shippingbox.fill" : "shippingbox",
                            bytes: manifest.downloadBytes,
                            installed: installed.contains(manifest.id)) {
                    state.downloadEngine(manifest)
                }
                EngineCPUChooser(group: group, selected: choice) { selectedID = $0 }
                    .frame(maxWidth: 350).padding(.leading, 44).padding(.bottom, 8)
            }
        }
    }
}

private struct DownloadRow: View {
    @Environment(AppState.self) private var state
    let title: String
    let detail: String
    let symbol: String
    let bytes: Int
    let installed: Bool
    let download: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(PeatTheme.accent)
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if installed {
                Label(L("Installed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(PeatTheme.success)
            } else {
                if bytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Button(L("Download"), systemImage: "arrow.down.circle", action: download)
                    .disabled(state.busy)
                    .accessibilityLabel(String(format: L("Download %@"), title))
            }
        }
        .padding(.vertical, 12)
    }
}
