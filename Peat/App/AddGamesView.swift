import SwiftUI
import PeatKit

/// Add Games stays in the library window. Installs use the activity strip.
struct AddGamesView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Launchers")).peatHeading(PeatTheme.heading)
                    if state.destinations.count > 1 {
                        Text(L("Choose a launcher, then the environment where you want to open or install it."))
                            .foregroundStyle(.secondary)
                    } else if let only = state.destinations.first {
                        Text(String(format: L("In the environment '%@'."), only.name)).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(GameLauncher.installable) { launcher in
                            if let recipe = AppState.recipe(launcher.id) {
                                LauncherTile(title: launcher.installerName, symbol: launcher.symbol,
                                             installed: !state.environments(with: launcher).isEmpty,
                                             busy: state.busy, choosesEnvironment: state.destinations.count > 1,
                                             blockedReason: recipe.blocked?.reason, flakyReason: recipe.flaky?.reason) {
                                    state.addLauncher(launcher)
                                }
                            }
                        }
                    }
                    Text(L("Kernel anti-cheat titles (Valorant, Fortnite, Destiny 2…) can’t work through Wine — check the compatibility database before big downloads."))
                        .font(.caption).foregroundStyle(PeatTheme.muted)
                }
                PreferenceSection(title: L("Store accounts"),
                                  subtitle: L("Connect once. Choose an environment when installing a Windows game.")) {
                    account("Epic Games", symbol: "bag", connected: state.epicSignedIn,
                            action: L("Connect Epic account…"),
                            detail: L("Install games directly with Legendary if the launcher reports error DP-07.")) {
                        state.showEpicSignIn = true
                    }
                    Divider()
                    account("GOG", symbol: "g.circle", connected: state.gogSignedIn,
                            action: L("Connect GOG account…")) { state.showGOGSignIn = true }
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text(L("Windows program")).peatHeading()
                    HStack(spacing: 10) {
                        Image(systemName: "app.dashed").foregroundStyle(PeatTheme.brass).frame(width: 20)
                        Text(L("Choose an .exe, .msi or .bat file, or drop it on this window."))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Choose a file…")) { state.chooseProgramToRun() }
                            .disabled(state.busy)
                    }
                    .frame(minHeight: 50)
                    .padding(.horizontal, 16)
                }
            }
            .padding(28)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(PeatBackdrop(scene: .library))
        .background { PageCancelShortcut { dismiss() } }
        .navigationTitle(L("Add Games"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func account(_ title: String, symbol: String, connected: Bool, action: String, detail: String? = nil,
                         perform: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(PeatTheme.brass).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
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

/// A file from Finder or a drop can arrive before an environment is chosen.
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
