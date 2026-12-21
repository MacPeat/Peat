import SwiftUI
import PeatKit

/// Add Games stays in the library window. Installs use the activity strip.
struct AddGamesView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Binding var programEnvironment: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Launchers")).font(.title3.bold())
                    if state.destinations.count > 1 {
                        Text(L("Choose a launcher, then the environment where you want to open or install it."))
                            .foregroundStyle(.secondary)
                    } else if let only = state.destinations.first {
                        Text(String(format: L("In the environment '%@'."), only.name)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        ForEach(GameLauncher.installable) { launcher in
                            if let recipe = AppState.recipe(launcher.id) {
                                LauncherTile(title: launcher.name, symbol: launcher.symbol,
                                             installed: !state.environments(with: launcher).isEmpty,
                                             busy: state.busy, choosesEnvironment: state.destinations.count > 1,
                                             blockedReason: recipe.blocked?.reason, flakyReason: recipe.flaky?.reason) {
                                    state.addLauncher(launcher)
                                }
                            }
                        }
                    }
                    Text(L("Kernel anti-cheat titles (Valorant, Fortnite, Destiny 2…) can’t work through Wine — check the compatibility database before big downloads."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                PreferenceSection(title: L("Store accounts"),
                                  subtitle: L("Connect once. Choose an environment when installing a Windows game.")) {
                    account("Epic Games", symbol: "bag", connected: state.epicSignedIn,
                            action: L("Connect Epic account…")) { state.showEpicSignIn = true }
                    Divider()
                    account("GOG", symbol: "g.circle", connected: state.gogSignedIn,
                            action: L("Connect GOG account…")) { state.showGOGSignIn = true }
                }
                PreferenceSection(title: L("Windows program")) {
                    ProgramEnvironmentMenu(selection: $programEnvironment)
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: "app.dashed").foregroundStyle(PeatTheme.accent).frame(width: 20)
                        Text(L("Choose an .exe, .msi or .bat file, or drop it on this window."))
                            .foregroundStyle(.secondary)
                        Spacer()
                        let destination = state.destinations.first { $0.name == programEnvironment }
                        Button(L("Choose a file…")) {
                            if let destination { state.chooseProgramToRun(in: destination.name) }
                        }
                        .disabled(destination == nil || state.busy)
                    }
                    .frame(minHeight: 50)
                }
            }
            .padding(28)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(PeatBackdrop())
        .background { PageCancelShortcut { dismiss() } }
        .navigationTitle(L("Add Games"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func account(_ title: String, symbol: String, connected: Bool, action: String,
                         perform: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(PeatTheme.accent).frame(width: 20)
            Text(title).fontWeight(.medium)
            Spacer()
            if connected {
                Label(L("Connected"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(PeatTheme.success)
            }
            Button(connected ? L("Manage…") : action, action: perform).disabled(state.busy)
        }
        .frame(minHeight: 50)
    }
}

struct ProgramRequest: Identifiable {
    let id = UUID()
    let url: URL
    let environment: String?
}

/// Standalone programs always require an explicit destination. Only a choice
/// on Add Games or a specific environment's Programs page can supply one.
struct ProgramEnvironmentMenu: View {
    @Environment(AppState.self) private var state
    @Binding var selection: String?
    @State private var creating = false

    var body: some View {
        let choices = state.destinations
        let value = choices.first { $0.name == selection }?.name ?? L("Choose environment…")
        Menu {
            ForEach(choices, id: \.name) { bottle in
                Button { selection = bottle.name } label: {
                    if selection == bottle.name {
                        Label(bottle.name, systemImage: "checkmark")
                    } else {
                        Text(verbatim: bottle.name)
                    }
                }
            }
            if !choices.isEmpty { Divider() }
            Button(L("New Environment…"), systemImage: "plus") { creating = true }
        } label: {
            SettingsRowLabel(title: L("Environment"), symbol: "cylinder.split.1x2",
                             value: value, valueColor: PeatTheme.accent)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel(L("Environment"))
        .accessibilityValue(value)
        .disabled(state.busy)
        .sheet(isPresented: $creating) {
            CreateBottleSheet(suggestedName: state.availableEnvironmentName("play"), installSteam: false) {
                selection = $0
            }
        }
    }
}

/// Navigation pages need an explicit Escape shortcut even when no control has keyboard focus.
struct PageCancelShortcut: View {
    let action: () -> Void

    var body: some View {
        Button(L("Done"), action: action)
            .keyboardShortcut(.cancelAction)
            .hidden()
            .accessibilityHidden(true)
    }
}
