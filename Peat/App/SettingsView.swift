import SwiftUI
import PeatKit
import Sparkle

private let settingsColumnWidth: CGFloat = 820

/// Advanced is the Settings window (⌘,): environments live here and nowhere else (UX plan §3.7,
/// canvas "Advanced: Settings"). Nothing here is needed to play a game.
struct SettingsView: View {
    let updater: SPUUpdater?
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            TabView(selection: $state.settingsTab) {
                Tab(L("General"), systemImage: "slider.horizontal.3", value: SettingsTab.general) {
                    GeneralPane(updater: updater)
                }
                Tab(L("Environments"), systemImage: "cylinder.split.1x2", value: SettingsTab.environments) {
                    EnvironmentsPane()
                }
                Tab(L("Engines"), systemImage: "gearshape.2", value: SettingsTab.engines) {
                    EnginePane()
                }
                Tab(L("Recipes"), systemImage: "list.bullet.rectangle", value: SettingsTab.recipes) {
                    RecipesPane()
                }
                Tab(L("Troubleshooting"), systemImage: "wrench.and.screwdriver", value: SettingsTab.troubleshooting) {
                    TroubleshootingPane()
                }
            }
            // The strip lives on the main window; a compact echo here so a repair or a new
            // environment started from Settings is not silent (review #14).
            if state.busy {
                Divider()
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L(state.busyTitle)).font(.callout).lineLimit(1)
                    if !state.stage.isEmpty { Text(L10n.activityStage(state.stage)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer()
                    if let stop = state.busyStop { Button(stop.label) { state.stopBusy() }.controlSize(.small) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            } else if let done = state.doneState {
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(PeatTheme.success)
                    Text(done.title).font(.callout).lineLimit(1)
                    Spacer()
                    if let title = done.ctaTitle, let action = done.cta {
                        Button(title) {
                            state.doneState = nil
                            action()
                        }.controlSize(.small)
                    }
                    Button(L("Dismiss")) { state.doneState = nil }.controlSize(.small)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .frame(minWidth: settingsColumnWidth, minHeight: 560)
        .background(PeatTheme.ground.ignoresSafeArea())
        // Reset on close so a shortcut can still select a specific tab before opening Settings.
        .onDisappear {
            state.pendingImport = nil
            state.environmentPage = nil
            state.settingsTab = .general
        }
        .sheet(isPresented: $state.showGPTKLicense) { GPTKLicenseSheet() }
    }
}

/// Keep the content centered while the native scroll edge under the tab bar spans the window.
struct SettingsScrollView<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: settingsColumnWidth)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Rows supply their own vertical spacing and share a single background.
struct PreferenceGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .peatPanel()
    }
}

struct PreferenceSection<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).peatHeading()
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            PreferenceGroup { content }
        }
    }
}

struct TroubleshootingPane: View {
    @Environment(AppState.self) private var state
    @State private var showLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("When a game misbehaves, the log of its last launch is what a report needs. Nothing here is sent anywhere without you."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(L("Show the logs folder")) { NSWorkspace.shared.open(state.paths.logs) }
                Button(L("Report a problem…")) {
                    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
                    Task.detached {
                        let url = BugReport.url(version: version)
                        await MainActor.run { _ = NSWorkspace.shared.open(url) }
                    }
                }
                Button(L("Show the last background task")) { showLog = true }
            }
            if let b = state.defaultBottle {
                Divider()
                Text(String(format: L("If Steam or a game is stuck, stop the environment's processes; the next Play starts fresh. Environment: %@."), b.name))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(L("Stop all processes")) { state.killBottle(b) }.disabled(state.busy)
            }
            Divider()
            CommandLineToolSettings()
            Spacer()
        }
        .padding(20)
        .sheet(isPresented: $showLog) { LogSheet() }
    }
}
