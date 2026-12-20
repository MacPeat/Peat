import PeatKit
import SwiftUI

/// The catalog is available before first launch and independent of custom
/// engine imports. Downloads never change the engine of an existing environment.
struct DownloadsPane: View {
    @Environment(AppState.self) private var state

    private var engines: [EngineManifest] {
        AppState.knownManifests.filter { $0.family != .highball && $0.runs(onMacOS: EngineManifest.currentMacOS) }
    }

    var body: some View {
        let releases = (try? BundledData.shared.rendererPackages) ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PreferenceSection(title: L("Wine engines"),
                                  subtitle: L("Choose a downloaded engine when you create or edit an environment.")) {
                    ForEach(engines) { manifest in
                        if manifest.id != engines.first?.id { Divider() }
                        let integrated = manifest.family == .metalSharp
                        DownloadRow(title: manifest.displayName,
                                    detail: integrated
                                        ? L("Includes Mullion, MetalVulkan, DXVK, D3DMetal 4 and WineMetalGL.")
                                        : L("Uses shared renderers. Requires Rosetta."),
                                    symbol: integrated ? "shippingbox.fill" : "shippingbox",
                                    bytes: manifest.downloadBytes,
                                    installed: state.engines.contains { $0.id == manifest.id && $0.isComplete }) {
                            state.downloadEngine(manifest)
                        }
                    }
                }
                PreferenceSection(title: L("Shared renderers"),
                                  subtitle: L("Download once for compatible Wine environments. MetalSharp Wine uses its built-in backends.")) {
                    ForEach(releases) { package in
                        if package.id != releases.first?.id { Divider() }
                        let hosts = engines.filter { !$0.compatibleRenderers(in: [package]).isEmpty }
                        let names = hosts.map(\.displayName).formatted(.list(type: .and))
                        let detail = switch package.mode {
                        case .vkd3d: L("VKD3D-Proton and DXVK • Experimental")
                        case .mullion: L("Direct3D 10–12 on Metal • Experimental")
                        case .winemetalgl: L("OpenGL on Metal • Experimental")
                        default: package.isStandard ? L("Standard") : L("Optional")
                        }
                        DownloadRow(title: package.displayName, detail: "\(detail) · \(names)",
                                    symbol: "square.3.layers.3d", bytes: package.downloadBytes,
                                    installed: state.installedRendererIDs.contains(package.id)) {
                            state.downloadRenderer(package)
                        }
                    }
                }
                Text(L("New Wine environments download the standard graphics packages they need. Choose a graphics mode in the environment or override it for one game."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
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
