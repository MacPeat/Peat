import PeatKit
import SwiftUI

/// A destination is scoped to one action. It never becomes a global selection.
struct EnvironmentRequest: Identifiable {
    let id = UUID()
    let title: String
    let names: [String]
    let launcher: GameLauncher?
    let canCreate: Bool
    let macAction: (@MainActor (AppState) -> Void)?
    let perform: @MainActor (AppState, Bottle) -> Void
}

extension AppState {
    var destinations: [Bottle] {
        bottles.filter { !deletingBottles.contains($0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func chooseEnvironment(_ title: String, among choices: [Bottle]? = nil,
                           launcher: GameLauncher? = nil, canCreate: Bool = false, alwaysAsk: Bool = false,
                           macAction: (@MainActor (AppState) -> Void)? = nil,
                           perform: @escaping @MainActor (AppState, Bottle) -> Void) {
        let options = choices ?? destinations
        if !alwaysAsk, macAction == nil, let name = EnvironmentDestination.resolved(options.map(\.name)),
           let only = options.first(where: { $0.name == name }) {
            perform(self, only)
        } else if options.isEmpty && !canCreate {
            macAction?(self)
        } else {
            pendingDestination = EnvironmentRequest(title: title, names: options.map(\.name),
                                                    launcher: launcher, canCreate: canCreate,
                                                    macAction: macAction, perform: perform)
        }
    }

    /// Dock and CLI links carry a store ID. Never choose between installations by recency.
    func playFromLink(_ item: LibraryItem) {
        let copies = item.installations
        guard copies.count > 1 else { play(copies[0]); return }
        let available = destinations.filter { bottle in
            copies.contains { $0.installed && $0.bottleName == bottle.name }
        }
        var native: (@MainActor (AppState) -> Void)?
        if let mac = copies.first(where: \.installedOnMac), prefersMacBuild(mac) {
            native = { state in
                if let live = state.liveInstallation(for: mac) { state.play(live) }
            }
        }
        chooseEnvironment(String(format: L("Play %@"), displayTitle(item)), among: available, macAction: native) { state, bottle in
            guard let copy = copies.first(where: { $0.bottleName == bottle.name }),
                  let live = state.liveInstallation(for: copy) else { return }
            state.play(live)
        }
    }
}

struct EnvironmentRequestSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let request: EnvironmentRequest
    @State private var creating = false

    var body: some View {
        if creating || (request.names.isEmpty && request.canCreate) {
            CreateBottleSheet(suggestedName: state.availableEnvironmentName(request.launcher?.name ?? "play"),
                              installSteam: false) { name in
                guard let bottle = state.destinations.first(where: { $0.name == name }) else { return }
                request.perform(state, bottle)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text(request.title).peatHeading(PeatTheme.heading)
                Text(L("Choose an environment")).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 0) {
                        if let macAction = request.macAction {
                            Button {
                                dismiss()
                                macAction(state)
                            } label: {
                                SettingsRowLabel(title: L("Mac version"), symbol: "apple.logo")
                            }
                            Divider()
                        }
                        ForEach(state.destinations.filter { request.names.contains($0.name) }, id: \.name) { bottle in
                            if bottle.name != request.names.first { Divider() }
                            Button {
                                dismiss()
                                guard let live = state.destinations.first(where: { $0.name == bottle.name }) else { return }
                                request.perform(state, live)
                            } label: {
                                SettingsRowLabel(title: bottle.name, symbol: "cylinder.split.1x2",
                                                 detail: state.engineMenu(currentID: bottle.settings.engineID)?.assignmentLabel,
                                                 value: request.launcher.map {
                                                     state.hasLauncher($0, in: bottle.name) ? L("Open") : L("Install")
                                                 }, valueColor: PeatTheme.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .peatPanel()
                }
                .frame(maxHeight: 340)
                .scrollBounceBehavior(.basedOnSize)
                .disabled(state.busy)
                HStack {
                    if request.canCreate {
                        Button(L("New Environment…"), systemImage: "plus") { creating = true }
                            .disabled(state.busy)
                    }
                    Spacer()
                    Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .padding(24).frame(width: 500)
            .presentationBackground(PeatTheme.ground)
        }
    }
}
