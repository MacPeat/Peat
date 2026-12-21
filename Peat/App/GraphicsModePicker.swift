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
    @Binding var selection: Renderer?

    var body: some View {
        let downloads = options.filter { $0.download != nil }
        Picker(L("Renderer"), selection: Binding(
            get: { selection },
            set: { mode in
                guard let mode else { selection = nil; return }
                guard let choice = options.first(where: { $0.mode == mode }) else { return }
                if let bottle, let package = choice.download {
                    state.downloadRenderer(package) {
                        guard let live = state.bottles.first(where: { $0.name == bottle.name }),
                              live.settings.engineID == manifest.id, let engine = state.engine(for: live),
                              engine.id == manifest.id, engine.selectedPackage(for: mode)?.id == package.id
                        else { return }
                        selection = mode
                    }
                } else {
                    selection = mode
                }
            }
        )) {
            Text(automatic).tag(Renderer?.none)
            Divider()
            ForEach(options.filter { $0.download == nil }) { option in
                Text(label(option)).tag(Renderer?.some(option.mode))
            }
            if !downloads.isEmpty {
                Section(bottle == nil ? L("Download during setup") : L("Download & use")) {
                    ForEach(downloads) { option in
                        Label(label(option), systemImage: "arrow.down.circle")
                            .tag(Renderer?.some(option.mode))
                    }
                }
            }
            if let selection, !options.contains(where: { $0.mode == selection }) {
                Text("\(Renderer.displayName(selection)) · \(L("Unavailable"))")
                    .tag(Renderer?.some(selection)).disabled(true)
            }
        }
        .pickerStyle(.menu)
        .disabled(state.busy)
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
    private var selection: Binding<Renderer?> {
        Binding(get: { live.settings.rendererExplicit ? live.settings.renderer : nil },
                set: { newValue in
                    var copy = live
                    copy.settings.rendererExplicit = newValue != nil
                    if let mode = newValue {
                        copy.settings.renderer = mode
                        if let engine = state.engine(for: copy), !copy.supportsDLSS(engine: engine, renderer: mode) {
                            copy.settings.dlssEnabled = false
                        }
                    }
                    state.update(copy)
                })
    }

    var body: some View {
        if let engine = state.engine(for: live), engine.id == live.settings.engineID {
            VStack(alignment: .leading, spacing: 6) {
                GraphicsBackendPicker(bottle: live, manifest: engine.manifest, options: engine.graphicsChoices,
                                      automatic: L("Automatic"), selection: selection)
                    .labelsHidden()
                let name = engine.graphicsName(live.settings.renderer)
                Text(live.settings.rendererExplicit
                     ? String(format: L("Use %@ unless a game has its own override or requires Direct3D 12."), name)
                     : String(format: L("Use each game’s recommended renderer, or %@ if there’s no recommendation."), name))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if engine.manifest.family == .wine {
                    versionPickers(engine)
                }
            }
        } else {
            Text(L("Engine missing")).foregroundStyle(.secondary)
        }
    }

    /// Exact pins are independent of the selected mode. A game can still use
    /// that mode when the environment itself is set to Automatic.
    @ViewBuilder private func versionPickers(_ engine: InstalledEngine) -> some View {
        let packages = (try? BundledData.shared.rendererPackages) ?? []
        let compatible = engine.manifest.compatibleRenderers(in: packages)
        let installed = compatible.filter { state.installedRendererIDs.contains($0.id) }
        ForEach(Renderer.allCases, id: \.self) { mode in
            let choices = installed.filter { $0.mode == mode }
            let pin = live.settings.rendererPackages[mode.rawValue]
            if choices.count > 1 || pin != nil {
                Picker(Renderer.displayName(mode), selection: Binding(
                    get: { pin ?? "" },
                    set: { id in
                        var copy = live
                        copy.settings.rendererPackages[mode.rawValue] = id.isEmpty ? nil : id
                        state.update(copy)
                    }
                )) {
                    Text(L("Standard")).tag("")
                    ForEach(choices) { package in
                        Text(package.displayName).tag(package.id)
                    }
                    if let pin, !choices.contains(where: { $0.id == pin }) {
                        Text("\(pin) · \(L("Missing"))").tag(pin).disabled(true)
                    }
                }
                .disabled(state.busy)
            }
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
