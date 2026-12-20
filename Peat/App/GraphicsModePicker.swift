import SwiftUI
import PeatKit

/// One picker for an environment's graphics mode (canvas "Advanced: Settings"). Automatic
/// means the compatibility database decides per game, with the environment's own mode for games
/// without a verdict; picking a mode makes it explicit, and recipes then leave it alone.
struct GraphicsModePicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle

    private var live: Bottle { state.bottles.first { $0.name == bottle.name } ?? bottle }
    private var engine: InstalledEngine? { state.engine(for: live) }

    private func name(_ mode: Renderer) -> String {
        engine?.graphicsName(mode) ?? GamePageCopy.plainName(mode)
    }

    private func packageSelection(for mode: Renderer) -> Binding<String> {
        Binding(get: { live.settings.rendererPackages[mode.rawValue] ?? "" }, set: { id in
            var copy = live
            copy.settings.rendererPackages[mode.rawValue] = id.isEmpty ? nil : id
            state.update(copy)
        })
    }

    /// nil = Automatic.
    private var selection: Binding<Renderer?> {
        Binding(get: { live.settings.rendererExplicit ? live.settings.renderer : nil },
                set: { newValue in
                    var copy = live
                    if let r = newValue { copy.settings.renderer = r; copy.settings.rendererExplicit = true }
                    else { copy.settings.rendererExplicit = false }
                    state.update(copy)
                })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Picker(L("Graphics mode"), selection: selection) {
                    Text(L("Automatic")).tag(Renderer?.none)
                    ForEach(engine?.graphicsModes ?? [], id: \.self) { mode in
                        Text(name(mode)).tag(Renderer?.some(mode))
                    }
                }
                .labelsHidden().frame(maxWidth: 260)
            }
            if let engine, engine.manifest.family == .wine {
                let packages = (try? BundledData.shared.rendererPackages) ?? []
                let installed = engine.manifest.compatibleRenderers(in: packages).filter { state.installedRendererIDs.contains($0.id) }
                ForEach(engine.graphicsModes, id: \.self) { mode in
                    let choices = installed.filter { $0.mode == mode }
                    if choices.count > 1 {
                        Picker(Renderer.displayName(mode), selection: packageSelection(for: mode)) {
                            Text(L("Standard")).tag("")
                            ForEach(choices) { package in
                                Text(package.displayName).tag(package.id)
                            }
                        }
                        .frame(maxWidth: 310)
                    }
                }
            }
            Text(live.settings.rendererExplicit
                 ? String(format: L("%@ for every game in this environment, whatever the database says. A game that only has DirectX 12 still gets a mode that has it."), name(live.settings.renderer))
                 : String(format: L("The mode verified for each game; %@ for games without a verdict."), name(live.settings.renderer)))
                .font(.caption).foregroundStyle(.secondary)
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
