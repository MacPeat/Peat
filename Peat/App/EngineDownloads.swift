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
    @State private var removing: RendererPackage?
    @State private var sizes: [String: Int64] = [:]

    var body: some View {
        let installed = state.installedRendererIDs
        let inUse = state.inUseRendererIDs
        let sections = RendererDownloadSection.grouped(state.rendererPackages, installed: installed, inUse: inUse)
        let compatibility = compatibilityLabels()
        let defaultID = defaultRenderer(in: state.rendererPackages)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Renderer Downloads")).peatHeading()
                Text(L("Downloading a version leaves your games unchanged. Choose it in Game settings for one game or in Environments for all games that use that renderer."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(sections) { section in
                PreferenceGroup {
                    ForEach(section.rows) { row in
                        if row.id != section.rows.first?.id { Divider() }
                        rendererRow(row, defaultID: defaultID, compatibility: compatibility)
                    }
                }
            }
        }
        .task(id: installed) {
            let store = state.rendererStore
            let packages = state.rendererPackages.filter { installed.contains($0.id) }
            let measured = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: packages.map { ($0.id, store.diskBytes(of: $0)) })
            }.value
            guard !Task.isCancelled else { return }
            sizes = measured.filter { $0.value > 0 }
        }
        .confirmationDialog(L10n.format("Remove %@?", removing?.displayName ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { package in
            Button(L("Remove"), role: .destructive) { state.removeRenderer(package) }
                .disabled(state.busy || !installed.contains(package.id) || inUse.contains(package.id))
            Button(L("Cancel"), role: .cancel) {}
        } message: { package in
            let warning = package.removalWarning ?? L("You can download this version again in Settings → Engines.")
            let space = sizes[package.id].map { L10n.format("Removing it frees %@.", Self.size($0)) }
            Text([warning, space].compactMap { $0 }.joined(separator: " "))
        }
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func rendererRow(_ row: RendererDownloadSection.Row, defaultID: String?,
                             compatibility: [String: String]) -> some View {
        let package = row.package
        let badge = package.isCustom ? L("Custom") : (package.id == defaultID ? L("Default") : nil)
        let previous = row.isPreviousBuild
        return DownloadRow(title: previous ? package.version : package.displayName,
                           detail: detail(package, compatibility: compatibility[package.id]),
                           symbol: previous ? "arrow.turn.down.right" : "square.3.layers.3d",
                           badge: badge, previousBuild: previous, retired: package.isInstalledOnly,
                           experimental: package.mode.experimentalDownloadDetail != nil) {
            if !row.alternatives.isEmpty {
                RendererDownloadMenu(versions: [package] + row.alternatives, compatibility: compatibility)
                    .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            }
        } actions: {
            if row.status == .available {
                DownloadButton(title: package.displayName, bytes: package.downloadBytes) {
                    state.downloadRenderer(package)
                }
            } else {
                if let bytes = sizes[package.id] {
                    Text(Self.size(bytes)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                if row.status == .inUse {
                    Label(L("In use"), systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(PeatTheme.success).fixedSize()
                } else {
                    Label(L("Unused"), systemImage: "archivebox")
                        .font(.headline).foregroundStyle(PeatTheme.warning).fixedSize()
                    Button(L("Remove…"), systemImage: "trash", role: .destructive) {
                        removing = package
                    }
                    .buttonStyle(.bordered).foregroundStyle(PeatTheme.error).fixedSize()
                    .disabled(state.busy)
                    .accessibilityLabel(L10n.format("Remove %@…", package.displayName))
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
            let compatible = menu?.options.compactMap { choice -> String? in
                guard let profile = profiles[choice.id], !profile.compatibleRenderers(in: [package]).isEmpty else { return nil }
                return choice.label.name
            } ?? []
            let names = compatible.formatted(.list(type: .and).locale(Locale(identifier: L10n.currentLanguage.rawValue)))
            return (package.id, names.isEmpty ? L("No compatible Wine build found.") : L10n.format("For %@", names))
        })
    }

    private func detail(_ package: RendererPackage, compatibility: String?) -> String {
        var parts = [compatibility ?? L("No compatible Wine build found.")]
        if package.isCustom {
            parts += [package.id, package.manifest.arch]
        } else if let note = package.mode.experimentalDownloadDetail {
            parts.append(note)
        }
        return parts.joined(separator: " · ")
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

struct DownloadRow<Tools: View, Actions: View>: View {
    let title: String
    let detail: String
    let symbol: String
    var badge: String?
    var previousBuild = false
    var retired = false
    var experimental = false
    @ViewBuilder let tools: Tools
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(previousBuild ? .title3 : .title2)
                .foregroundStyle(previousBuild ? PeatTheme.muted : PeatTheme.accent)
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { heading }
                    VStack(alignment: .leading, spacing: 4) { heading }
                }
                Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if retired {
                    Label(L("Can’t be downloaded again"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(PeatTheme.warning)
                }
                HStack(spacing: 12) { tools }.font(.callout)
            }
            Spacer(minLength: 0)
            actions
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private var heading: some View {
        if previousBuild {
            Label(L("Previous build"), systemImage: "clock.arrow.circlepath")
                .font(.body.weight(.semibold))
                .foregroundStyle(PeatTheme.warning)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(PeatTheme.warning.opacity(0.14), in: .rect(cornerRadius: 6))
                .fixedSize()
        }
        Text(verbatim: title).font(.headline).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        if let badge { DownloadBadge(title: badge) }
        if experimental { ExperimentalRendererTag() }
    }
}

struct DownloadButton: View {
    @Environment(AppState.self) private var state
    let title: String
    let bytes: Int
    var repair = false
    let download: () -> Void

    var body: some View {
        if bytes > 0 {
            Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                .monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        if repair {
            Button(L("Reinstall engine"), systemImage: "wrench.and.screwdriver", action: download)
                .disabled(state.busy)
        } else {
            Button(L("Download"), systemImage: "arrow.down.circle", action: download)
                .buttonStyle(.borderless)
                .tint(PeatTheme.muted)
                .font(.callout)
                .fixedSize()
                .disabled(state.busy)
                .accessibilityLabel(L10n.format("Download %@", title))
        }
    }
}
