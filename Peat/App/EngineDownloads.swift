import PeatKit
import SwiftUI

extension Renderer {
    /// Only the shared Wine downloads are experimental. MetalSharp ships its own builds.
    var experimentalDownloadDetail: String? {
        switch self {
        case .vkd3d: L("VKD3D-Proton and DXVK")
        case .mullion: L("Direct3D 10–12 on Metal")
        case .winemetalgl: L("OpenGL on Metal")
        default: nil
        }
    }
}

struct SharedRendererDownloads: View {
    @Environment(AppState.self) private var state
    let menu: EngineMenu?

    var body: some View {
        let catalog = state.rendererPackages.filter { !$0.isCustom }
        let groups = RendererPackage.downloadGroups(catalog)
        let custom = state.rendererPackages.filter(\.isCustom)
        let compatibility = compatibilityLabels()
        let defaultID = defaultRenderer(in: catalog)
        PreferenceSection(title: L("Shared renderers"),
                          subtitle: L("Download once for compatible Wine environments. MetalSharp Wine uses its built-in backends.")) {
            ForEach(groups + custom.map { [$0] }, id: \.first?.id) { versions in
                let package = versions[0]
                if package.id != (groups.first?.first?.id ?? custom.first?.id) { Divider() }
                DownloadRow(title: package.displayName, detail: detail(package, compatibility: compatibility[package.id]),
                            symbol: "square.3.layers.3d",
                            badge: package.isCustom ? L("Custom") : (package.id == defaultID ? L("Default") : nil),
                            experimental: package.mode.experimentalDownloadDetail != nil,
                            bytes: package.downloadBytes, installed: state.installedRendererIDs.contains(package.id)) {
                    state.downloadRenderer(package)
                } tools: {
                    if versions.count > 1 {
                        RendererVersionMenu(versions: versions, compatibility: compatibility)
                            .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
                    }
                }
            }
        }
    }

    /// The fallback for a fresh environment using the catalog's default Wine.
    /// Automatic mode can still use a different renderer for a game's recipe.
    private func defaultRenderer(in catalog: [RendererPackage]) -> String? {
        guard let engine = AppState.bundledManifest else { return nil }
        let standard = engine.compatibleRenderers(in: catalog).filter(\.isStandard)
        for mode in engine.adapter.fallbackOrder {
            if let package = standard.first(where: { $0.mode == mode }) { return package.id }
        }
        return nil
    }

    /// Resolve every release independently. An older version can support fewer engines.
    private func compatibilityLabels() -> [String: String] {
        let builds = state.engines.map(\.manifest) + AppState.knownManifests
        let profiles = Dictionary(builds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Dictionary(uniqueKeysWithValues: state.rendererPackages.map { package in
            let families = menu?.groups.filter { group in
                group.variants.contains { profiles[$0.id]?.compatibleRenderers(in: [package]).isEmpty == false }
            } ?? []
            let names = families.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: L10n.currentLanguage.rawValue)))
            return (package.id, names.isEmpty ? L("No compatible Wine build found.") : L10n.format("For %@", names))
        })
    }

    private func detail(_ package: RendererPackage, compatibility: String?) -> String {
        let engines = compatibility ?? L("No compatible Wine build found.")
        if package.isCustom {
            return [engines, package.id, package.manifest.arch].joined(separator: " · ")
        }
        let note = package.mode.experimentalDownloadDetail ?? (package.isStandard ? nil : L("Optional"))
        return [engines, note].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct DownloadBadge: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary)
            .fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.quaternary, in: .rect(cornerRadius: 5))
    }
}

private struct ExperimentalRendererTag: View {
    @State private var showingExplanation = false

    var body: some View {
        let explanation = L("Peat checks which Wine builds can use this renderer. Each game needs separate testing and may have graphics issues or fail to start.")
        Button {
            showingExplanation.toggle()
        } label: {
            DownloadBadge(title: L("Experimental"))
        }
        .buttonStyle(.plain)
        .help(explanation)
        .accessibilityHint(explanation)
        .popover(isPresented: $showingExplanation) {
            Text(explanation)
                .frame(width: 260, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
        }
    }
}

struct DownloadRow<Tools: View>: View {
    @Environment(AppState.self) private var state
    let title: String
    let detail: String
    let symbol: String
    var badge: String?
    var experimental = false
    let bytes: Int
    let installed: Bool
    var repair = false
    let download: () -> Void
    @ViewBuilder let tools: Tools

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(PeatTheme.accent)
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: title).font(.headline).textSelection(.enabled)
                    if let badge { DownloadBadge(title: badge) }
                    if experimental { ExperimentalRendererTag() }
                }
                Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) { tools }.font(.callout)
            }
            Spacer(minLength: 0)
            if installed {
                Label(L("Installed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(PeatTheme.success).fixedSize()
            } else {
                if bytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                        .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                Button(repair ? L("Reinstall engine") : L("Download"),
                       systemImage: repair ? "wrench.and.screwdriver" : "arrow.down.circle", action: download)
                    .disabled(state.busy)
                    .accessibilityLabel(repair ? L("Reinstall engine") : String(format: L("Download %@"), title))
            }
        }
        .padding(.vertical, 12)
    }
}
