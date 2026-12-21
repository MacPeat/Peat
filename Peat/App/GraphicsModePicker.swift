import SwiftUI
import PeatKit

/// Shared by the environment and per-game selectors. Each mode appears once.
/// An optional package becomes the active choice only after installation.
struct GraphicsBackendPicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle?
    let manifest: EngineManifest
    let options: [GraphicsChoice]
    let automatic: String
    let selection: Renderer?
    var automaticMode: Renderer?
    let pins: [String: String]
    var isGame = false
    let choose: (Renderer?, RendererPreference.Version?) -> Void

    private var packageID: String? {
        selection.flatMap { pins[$0.rawValue] }
    }

    /// An automatic environment may still supply a particular D3DMetal version
    /// to recipes. It should never need to switch every game to D3DMetal first.
    private var versions: [RendererPackage] {
        if let mode = selection ?? automaticMode { return manifest.rendererVersions(for: mode) }
        guard !isGame, bottle != nil else { return [] }
        return options.flatMap { choice -> [RendererPackage] in
            let releases = manifest.rendererVersions(for: choice.mode)
            return releases.count > 1 ? releases : []
        }
    }

    private var currentLabel: String {
        guard let selection else { return automatic }
        if let packageID, !versions.contains(where: { $0.id == packageID }) {
            return "\(packageID) · \(L("Unavailable"))"
        }
        guard let choice = options.first(where: { $0.mode == selection }) else {
            return "\(Renderer.displayName(selection)) · \(L("Unavailable"))"
        }
        return packageID == nil ? choice.name : "\(choice.name) · \(L("Pinned"))"
    }

    var body: some View {
        if bottle == nil {
            LabeledContent(L("Renderer")) { menu }
        } else {
            menu
        }
    }

    private var menu: some View {
        let downloads = options.filter { $0.download != nil }
        return Menu {
            Button { choose(nil, nil) } label: {
                if selection == nil { Label(automatic, systemImage: "checkmark") }
                else { Text(automatic) }
            }
            Divider()
            ForEach(options.filter { $0.download == nil }) { option in
                Button { select(option) } label: {
                    if selection == option.mode { Label(label(option), systemImage: "checkmark") }
                    else { Text(label(option)) }
                }
            }
            if !downloads.isEmpty {
                Section(bottle == nil ? L("Download during setup") : L("Download & use")) {
                    ForEach(downloads) { option in
                        Button { select(option) } label: {
                            Label(label(option), systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
            if versions.count > 1 {
                Divider()
                RendererVersionMenu(versions: versions, pins: pins,
                                    scope: isGame ? L("This game") : L("This environment")) { package in
                    installIfNeeded(package) {
                        choose(package.mode, package.isStandard ? .recommended : .pinned(package.id))
                    }
                }
            }
        } label: {
            Text(verbatim: currentLabel)
        }
        .accessibilityLabel(L("Renderer"))
        .accessibilityValue(currentLabel)
        .disabled(state.busy)
    }

    private func select(_ option: GraphicsChoice) {
        installIfNeeded(option.download) {
            // Reselecting the current mode must not lose a pin.
            if option.mode != selection || (packageID != nil && !versions.contains { $0.id == packageID }) {
                choose(option.mode, nil)
            }
        }
    }

    private func installIfNeeded(_ package: RendererPackage?, then apply: @escaping @MainActor () -> Void) {
        guard let bottle, let package else { apply(); return }
        state.downloadRenderer(package) {
            guard let live = state.bottles.first(where: { $0.name == bottle.name }),
                  live.settings.engineID == manifest.id, let engine = state.engine(for: live),
                  engine.id == manifest.id,
                  engine.manifest.rendererVersions(for: package.mode).contains(where: { $0.id == package.id })
            else { return }
            apply()
        }
    }

    private func label(_ choice: GraphicsChoice) -> String {
        let detail = switch choice.mode {
        case .dxmt: "Direct3D 11"
        case .mullion: manifest.family == .metalSharp ? "Direct3D 9–12" : "Direct3D 10–12"
        case .dxvk: "Vulkan"
        case .vkd3d: manifest.family == .highball ? "Direct3D 12" : "VKD3D-Proton + DXVK"
        case .d3dmetal: "Direct3D 11–12"
        case .winemetalgl, .wined3d: "OpenGL"
        }
        var parts = [choice.name, detail]
        if manifest.family == .wine, [.mullion, .vkd3d, .winemetalgl].contains(choice.mode) {
            parts.append(L("Experimental"))
        }
        if choice.needsLicense { parts.append(L("License required")) }
        if let download = choice.download {
            let size = ByteCountFormatter.string(fromByteCount: Int64(download.downloadBytes), countStyle: .file)
            parts.append(download.downloadBytes > 0 ? "\(L("Download")) \(size)" : L("Download"))
        }
        return parts.joined(separator: " · ")
    }
}

struct GraphicsModePicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle

    private var live: Bottle { state.bottles.first { $0.name == bottle.name } ?? bottle }

    /// nil means that per-game compatibility recommendations can override the default.
    private var selection: Renderer? { live.settings.rendererExplicit ? live.settings.renderer : nil }

    private func choose(_ mode: Renderer?, version: RendererPreference.Version?) {
        var copy = live
        if let version, let mode {
            copy.settings.rendererPackages[mode.rawValue] = version.packageID
        } else {
            copy.settings.rendererExplicit = mode != nil
            if let mode { copy.settings.renderer = mode }
        }
        if let engine = state.engine(for: copy), !copy.supportsDLSS(engine: engine, renderer: copy.settings.renderer) {
            copy.settings.dlssEnabled = false
        }
        state.update(copy)
    }

    var body: some View {
        if let engine = state.engine(for: live), engine.id == live.settings.engineID {
            VStack(alignment: .leading, spacing: 6) {
                GraphicsBackendPicker(bottle: live, manifest: engine.manifest, options: engine.graphicsChoices,
                                      automatic: L("Automatic"), selection: selection,
                                      pins: live.settings.rendererPackages,
                                      choose: choose)
                let name = engine.graphicsName(live.settings.renderer)
                Text(live.settings.rendererExplicit
                     ? String(format: L("Use %@ unless a game has its own override or requires Direct3D 12."), name)
                     : String(format: L("Use each game’s recommended renderer, or %@ if there’s no recommendation."), name))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if selection == nil, !live.settings.rendererPackages.isEmpty {
                    let pinned = live.settings.rendererPackages.keys.sorted().compactMap(Renderer.init(rawValue:))
                    Text(([L("Pinned")] + pinned.map(engine.graphicsName)).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            Text(L("Engine missing")).foregroundStyle(.secondary)
        }
    }
}

/// Installed Windows components as chips, with Add for the rest (canvas "Windows components").
struct WindowsComponentsRow: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle

    var body: some View {
        let live = state.bottles.first { $0.name == bottle.name } ?? bottle
        let tweaks = AppState.tweakRecipes()
        let installed = tweaks.filter { live.settings.recipes.contains($0.id) || state.tweakIsInstalled($0, in: live) }
        let missing = tweaks.filter { r in !installed.contains { $0.id == r.id } }
        ChipFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(installed, id: \.id) { r in
                Label(r.title, systemImage: "checkmark").font(.caption.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(PeatTheme.success.opacity(0.18))).foregroundStyle(PeatTheme.success)
            }
            if installed.isEmpty { Text(L("None yet")).font(.caption).foregroundStyle(.secondary) }
            if !missing.isEmpty {
                Menu {
                    ForEach(missing, id: \.id) { r in
                        Button(r.title) { state.applyRecipe(r.id, to: live) }
                    }
                } label: { Text(L("Add")).font(.caption) }
                .menuStyle(.borderlessButton).fixedSize().disabled(state.busy)
            }
        }
    }
}

private struct ChipFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrange(proposal: proposal, subviews: subviews)
        let itemProposal = ProposedViewSize(width: bounds.width, height: nil)
        for (subview, origin) in zip(subviews, layout.origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                anchor: .topLeading,
                proposal: itemProposal
            )
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> FlowWrap.Arrangement {
        let itemProposal = ProposedViewSize(width: proposal.width, height: nil)
        let sizes = subviews.map { $0.sizeThatFits(itemProposal) }
        return FlowWrap.arrange(
            sizes: sizes,
            maxWidth: proposal.width,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing
        )
    }
}
