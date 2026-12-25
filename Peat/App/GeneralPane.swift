import SwiftUI
import PeatKit
import Sparkle

/// App preferences apply across games and environments.
struct GeneralPane: View {
    let updater: SPUUpdater?
    @Environment(AppState.self) private var state
    @AppStorage(AchievementToast.enabledDefaultsKey) private var achievementPopups = true
    @AppStorage(AppState.relaunchDefaultsKey) private var relaunchMacGames = false

    var body: some View {
        @Bindable var state = state
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PreferenceSection(title: L("Mac games")) {
                    if state.steamForMacInstalled || !state.includeMacSteam {
                        PreferenceToggle(title: L("Show games from Steam for Mac"),
                                         detail: L("If both versions are installed, Play opens the Mac version."),
                                         isOn: $state.showMacSteamGames)
                        Divider()
                    }
                    PreferenceToggle(title: L("Open GOG and Epic Mac games through Peat"),
                                     detail: L("Peat restarts games opened elsewhere for GOG achievements, cloud saves or Epic sign-in. This only happens while Peat is open and idle."),
                                     isOn: $relaunchMacGames)
                }
                PreferenceSection(title: L("Game activity")) {
                    PreferenceToggle(title: L("Share game activity with Discord"),
                                     detail: L("Show what you’re playing while both apps are open."),
                                     isOn: $state.discordSharingEnabled)
                    Divider()
                    PreferenceToggle(title: L("Show GOG achievement pop-ups"),
                                     detail: L("Play a sound and briefly show a badge when you unlock an achievement."),
                                     isOn: $achievementPopups, preview: state.previewAchievementPopup)
                }
                StoragePreferences()
                ShortcutFolderPreferences()
                if let updater { UpdatePreferences(updater: updater) }
            }
            .padding(28)
        }
    }
}

private struct ShortcutFolderPreferences: View {
    @Environment(AppState.self) private var state

    var body: some View {
        PreferenceSection(title: L("Mac shortcut folder"),
                          subtitle: L("New game and launcher shortcuts go here. Existing shortcuts stay where you put them.")) {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(verbatim: (state.shortcutFolder.path as NSString).abbreviatingWithTildeInPath)
                        .font(.callout.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "folder").foregroundStyle(PeatTheme.accent)
                }
                HStack {
                    Button(L("Choose folder…")) { state.chooseShortcutFolder() }
                    Button(L("Use default folder")) { state.shortcutFolderPath = nil }
                        .disabled(state.shortcutFolderPath == nil)
                }
            }
            .padding(.vertical, 12)
        }
    }
}

/// Sparkle owns these preferences, including choices made in its permission prompt.
private struct UpdatePreferences: View {
    let updater: SPUUpdater
    @State private var checks = false
    @State private var downloads = false

    var body: some View {
        PreferenceSection(title: L("Peat updates")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(L("Automatically check for updates"), isOn: Binding(
                    get: { checks }, set: { updater.automaticallyChecksForUpdates = $0 }
                ))
                Toggle(L("Automatically download and install updates"), isOn: Binding(
                    get: { downloads }, set: { updater.automaticallyDownloadsUpdates = $0 }
                ))
                .disabled(!checks)
            }
            .toggleStyle(.checkbox)
            .padding(.vertical, 12)
        }
        .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { checks = $0 }
        .onReceive(updater.publisher(for: \.automaticallyDownloadsUpdates)) { downloads = $0 }
    }
}

private struct StoragePreferences: View {
    @Environment(AppState.self) private var state
    @State private var destination: URL?
    @State private var problem: String?

    var body: some View {
        let location = state.homeUnavailable ?? state.paths.home
        PreferenceSection(title: L("Storage"), subtitle: L("This folder contains Peat’s engines, renderers, downloads and all environments.")) {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(verbatim: location.path).font(.callout).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "folder").foregroundStyle(PeatTheme.accent)
                }
                if state.paths.homeSource == .environment {
                    Text(L("PEAT_HOME sets this location for the current session."))
                        .font(.callout).foregroundStyle(.secondary)
                } else if state.homeUnavailable != nil {
                    Text(L("Your Peat folder is not connected")).foregroundStyle(PeatTheme.warning)
                } else {
                    HStack {
                        Button(L("Move Peat Data…"), action: chooseFolder)
                        if state.paths.homeSource == .configured {
                            Button(L("Move Back to Default…")) { destination = PeatPaths.defaultHome }
                                .help(PeatPaths.defaultHome.path)
                        }
                    }
                    .disabled(state.busy)
                }
                if let problem {
                    Text(problem).foregroundStyle(PeatTheme.warning).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 12)
        }
        .alert(destination.map { String(format: L("Move Peat's data to %@?"), $0.lastPathComponent) } ?? "",
               isPresented: Binding(get: { destination != nil }, set: { if !$0 { destination = nil } }),
               presenting: destination) { target in
            Button(L("Move now")) { state.moveHome(to: target) }.disabled(state.busy)
            Button(L("Cancel"), role: .cancel) {}
        } message: { target in
            let copy = String(format: L("Peat will copy all data to %@ and verify it before removing the originals from %@. Relaunch Peat when the move finishes."), target.path, state.paths.home.path)
            if let warning = PeatPaths.locationWarning(target) {
                Text(L(warning) + "\n\n" + copy)
            } else {
                Text(copy)
            }
        }
    }

    private func chooseFolder() {
        problem = nil
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Use this folder")
        panel.message = L("Peat will keep its engines and environments in this folder. Pick a drive with room to spare: Peat checks the folder before moving anything, and says so if the drive cannot hold an environment.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let folder = URL(filePath: url.path, directoryHint: .isDirectory)
        guard folder.standardizedFileURL != state.paths.home.standardizedFileURL else { return }
        if let reason = PeatPaths.locationProblem(folder) { problem = L(reason); return }
        destination = folder
    }
}

private extension AppState {
    var showMacSteamGames: Bool {
        get { includeMacSteam }
        set { setIncludeMacSteam(newValue) }
    }
}

private struct PreferenceToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var preview: (() -> Void)?

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(title, isOn: $isOn)
                    .toggleStyle(.checkbox)
                    .fontWeight(.medium)
                    .tint(PeatTheme.action)
                    .accessibilityHint(detail)
                Text(detail)
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.leading, 21)
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let preview { Button(L("Preview"), action: preview).controlSize(.small) }
        }
        .padding(.vertical, 12)
    }
}
