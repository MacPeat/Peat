import PeatKit
import SwiftUI

struct KeepEngineVersionToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(L("Keep This Version"), isOn: $isOn)
            .toggleStyle(.checkbox)
            .help(L("Keep the engine and renderer versions for this environment and hide update offers. You can still change versions manually."))
    }
}

struct EnvironmentEngineUpdates: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    let menu: EngineMenu
    @State private var update: AppState.EngineTransition?
    @State private var reviewingRenderers = false

    private var rendererUpdates: [RendererPackage] {
        guard let engine = state.engines.first(where: { $0.id == bottle.settings.engineID }) else { return [] }
        return engine.proposedRendererUpdates(for: bottle.settings, in: state.rendererPackages,
                                             installed: state.installedRendererIDs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            KeepEngineVersionToggle(isOn: Binding(
                get: { bottle.settings.engineVersionPinned },
                set: { state.setEnginePinned($0, for: bottle) }
            ))
            if bottle.settings.engineVersionPinned {
                Text(L("Engine and renderer versions stay fixed for this environment."))
                    .font(.caption).foregroundStyle(.secondary)
            } else if let revision = menu.proposedUpdate(for: bottle.settings) {
                offer(L10n.format("%@ is available.", revision.revisionLabel ?? revision.displayName)) {
                    update = .init(bottleName: bottle.name, targetID: revision.id, updateFromID: bottle.settings.engineID)
                }
            } else if !rendererUpdates.isEmpty {
                offer(L("Renderer updates are available.")) { reviewingRenderers = true }
            } else {
                Text(L("Peat asks before updating this environment."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .disabled(state.busy)
        .sheet(item: $update) { EngineTransitionSheet(transition: $0) }
        .sheet(isPresented: $reviewingRenderers) {
            RendererUpdateSheet(bottle: bottle, updates: rendererUpdates)
        }
    }

    private func offer(_ message: String, review: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(message).font(.callout)
            Button(L("Review Update…"), action: review)
                .controlSize(.small).fixedSize()
        }
    }
}

private struct RendererUpdateSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    let updates: [RendererPackage]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.format("Update Renderers for ‘%@’", bottle.name)).peatHeading(PeatTheme.heading)
            Text(L("All programs in this environment will use the new versions the next time they start. The engine revision and your explicit renderer choices stay the same."))
                .font(.callout).foregroundStyle(.secondary)
            ForEach(updates) { package in
                let id = bottle.settings.resolvedRendererPackages?[package.mode.rawValue]
                let old = state.rendererPackages.first { $0.id == id }?.displayName ?? id
                LabeledContent {
                    if !state.installedRendererIDs.contains(package.id) {
                        Text(L("Download")).foregroundStyle(.secondary)
                    }
                } label: {
                    Text(verbatim: [old, package.displayName].compactMap { $0 }.joined(separator: " → "))
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Update")) {
                    state.updateRenderers(updates, for: bottle)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .peatProminentButton()
                .disabled(state.busy || updates.isEmpty)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(22)
        .frame(width: 480)
        .presentationBackground(PeatTheme.ground)
    }
}
