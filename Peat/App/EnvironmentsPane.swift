import PeatKit
import SwiftUI

struct EnvironmentsPane: View {
    @Environment(AppState.self) private var state
    @State private var showCreate = false
    @State private var pendingDelete: String?

    private var selected: Bottle? {
        state.bottles.first { $0.name == state.selectedBottle } ?? state.defaultBottle
    }

    var body: some View {
        @Bindable var state = state
        NavigationStack {
            SettingsScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(L("Environments")).peatHeading(PeatTheme.heading)
                        Spacer()
                        Button(L("New Environment…"), systemImage: "plus") { showCreate = true }
                            .disabled(state.busy)
                    }
                    if let bottle = selected {
                        EnvironmentOverview(bottle: bottle, pendingDelete: $pendingDelete)
                            .id(bottle.name)
                    } else if state.damagedBottles.isEmpty {
                        ContentUnavailableView {
                            Label(L("No environments"), systemImage: "cylinder.split.1x2")
                        } description: {
                            Text(L("Create an environment to install Windows games and programs."))
                        }
                    }
                    ForEach(state.damagedBottles) { damaged in
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PeatTheme.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(damaged.name).font(.headline)
                                Text(damaged.reason).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L("Delete…"), role: .destructive) { pendingDelete = damaged.name }
                                .disabled(state.busy || state.deletingBottles.contains(damaged.name))
                        }
                        .padding(12)
                        .peatPanel()
                    }
                }
                .padding(24)
            }
            .background(PeatTheme.ground.ignoresSafeArea())
            .navigationDestination(item: $state.environmentPage) { page in
                if let bottle = selected {
                    EnvironmentDetail(bottle: bottle, page: page)
                }
            }
            .sheet(isPresented: $showCreate) {
                CreateBottleSheet(suggestedName: state.availableEnvironmentName("play"))
            }
            .deleteEnvironmentDialog(pendingDelete, isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ))
        }
    }
}

private struct EnvironmentOverview: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    @Binding var pendingDelete: String?

    var body: some View {
        let deleting = state.deletingBottles.contains(bottle.name)
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "cylinder.split.1x2")
                    .font(.title).foregroundStyle(PeatTheme.brass)
                    .frame(width: 44, height: 44)
                    .peatPanel()
                    .accessibilityHidden(true)
                EnvironmentIdentity(bottle: bottle)
                Spacer()
                if deleting {
                    Text(L("deleting…")).foregroundStyle(.secondary)
                } else {
                    EnvironmentActions(bottle: bottle, pendingDelete: $pendingDelete)
                }
            }
            PreferenceGroup {
                EnvironmentEnginePicker(bottle: bottle)
                Divider()
                GraphicsModePicker(bottle: bottle)
                Divider()
                EnvironmentLink(page: .components, value: String(format: L("%d installed"), installedComponents))
            }
            .disabled(deleting)
            EnvironmentRendererVersions(bottle: bottle)
                .disabled(deleting)
            PreferenceGroup {
                EnvironmentLink(page: .programs, detail: L("Run or uninstall Windows programs."))
                Divider()
                EnvironmentLink(page: .advanced, detail: L("Display, input and Windows compatibility."))
            }
            .disabled(deleting)
        }
    }

    private var installedComponents: Int {
        AppState.tweakRecipes().count { recipe in
            !state.isApplying(recipe, in: bottle)
                && (bottle.settings.recipes.contains(recipe.id) || state.tweakIsInstalled(recipe, in: bottle))
        }
    }
}

private struct EnvironmentIdentity: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle

    var body: some View {
        let footprint = LibraryIndex.footprint(of: bottle.name, items: state.libraryInstallations,
                                               steamGames: state.gamesByBottle[bottle.name] ?? [])
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                if state.bottles.count > 1 {
                    Menu {
                        Picker(L("Environment"), selection: Binding(
                            get: { bottle.name }, set: { state.selectedBottle = $0 }
                        )) {
                            ForEach(state.bottles, id: \.name) { option in
                                Text(verbatim: option.name).tag(option.name)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: bottle.name).font(.title3.bold()).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true)
                        }
                        .foregroundStyle(PeatTheme.accent)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .help(bottle.name)
                    .accessibilityLabel(L("Environment")).accessibilityValue(bottle.name)
                } else {
                    Text(verbatim: bottle.name).font(.title3.bold()).lineLimit(1)
                }
                if bottle.name == state.defaultBottle?.name {
                    Text(L("Default")).font(.caption.weight(.semibold))
                        .foregroundStyle(PeatTheme.success)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(PeatTheme.success.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            let count = footprint.count == 1 ? L("1 game") : String(format: L("%d games"), footprint.count)
            let size = ByteCountFormatter.string(fromByteCount: footprint.bytes, countStyle: .file)
            Text(footprint.bytes > 0 ? "\(count) · \(size)" : count)
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

private struct EnvironmentActions: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    @Binding var pendingDelete: String?
    @State private var pending: Action?
    @State private var showRename = false

    private enum Action {
        case duplicate, repair, stop

        func title(for name: String) -> String {
            switch self {
            case .duplicate: String(format: L("Duplicate “%@”?"), name)
            case .repair: String(format: L("Repair “%@”?"), name)
            case .stop: String(format: L("Stop all processes in “%@”?"), name)
            }
        }

        var message: String {
            switch self {
            case .duplicate: L("Peat closes Windows programs in this environment before copying it. The copy may take several gigabytes.")
            case .repair: L("Peat closes Windows programs in this environment and runs Windows setup again. Your games and Steam sign-in stay in place.")
            case .stop: L("All Windows programs in this environment will close. Unsaved changes may be lost.")
            }
        }
    }

    var body: some View {
        let missing = !state.engines.contains { $0.id == bottle.settings.engineID && $0.isComplete }
        Menu(L("Actions")) {
            Button(L("Show Windows Drive in Finder"), systemImage: "folder") { NSWorkspace.shared.open(bottle.driveC) }
            Button(L("Test Controllers…"), systemImage: "gamecontroller") { state.openControllerTest(in: bottle) }
                .disabled(state.busy || missing)
            Divider()
            Button(L("Rename Environment…"), systemImage: "pencil") { showRename = true }
                .disabled(state.busy)
            Button(L("Duplicate Environment…"), systemImage: "plus.square.on.square") { pending = .duplicate }
                .disabled(state.busy)
            Button(L("Repair Environment…"), systemImage: "wrench.and.screwdriver") { pending = .repair }
                .disabled(state.busy || missing)
            Button(L("Stop All Processes…"), systemImage: "stop.circle") { pending = .stop }
                .disabled(state.busy || missing)
            Divider()
            Button(L("Delete Environment…"), systemImage: "trash", role: .destructive) {
                pendingDelete = bottle.name
            }
            .disabled(state.busy)
        }
        .fixedSize()
        .accessibilityLabel(String(format: L("Actions for %@"), bottle.name))
        .sheet(isPresented: $showRename) { RenameEnvironmentSheet(bottle: bottle) }
        .confirmationDialog(pending?.title(for: bottle.name) ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { action in
            switch action {
            case .duplicate: Button(L("Duplicate")) { state.duplicateBottle(bottle) }
            case .repair: Button(L("Repair")) { state.repairBottle(bottle) }
            case .stop: Button(L("Stop All"), role: .destructive) { state.killBottle(bottle) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }
}

private struct RenameEnvironmentSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    @State private var name: String
    @State private var error: String?

    init(bottle: Bottle) {
        self.bottle = bottle
        _name = State(initialValue: bottle.name)
    }

    var body: some View {
        let running = state.sessionRuns(in: bottle) || state.steamClients.contains(bottle.name)
        let problem = running ? L("Close all programs in this environment before renaming it.")
            : state.environmentNameProblem(name, excluding: bottle.name)
        let unchanged = name.trimmingCharacters(in: .whitespaces) == bottle.name
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Rename environment")).peatHeading(PeatTheme.heading)
            TextField(L("Name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .disabled(state.busy)
                .onChange(of: name) { error = nil }
            if let message = problem ?? error {
                Text(message).font(.callout).foregroundStyle(PeatTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(state.busy)
                Button(L("Rename")) {
                    error = nil
                    state.renameBottle(bottle, to: name) { result in
                        switch result {
                        case .success: dismiss()
                        case .failure(let failure): error = AppState.message(for: failure)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(state.busy || unchanged || problem != nil)
            }
        }
        .padding(24)
        .frame(width: 420)
        .presentationBackground(PeatTheme.ground)
        .interactiveDismissDisabled(state.busy)
    }
}

private extension EnvironmentPage {
    var title: String {
        switch self {
        case .programs: L("Programs & Launchers")
        case .components: L("Windows Components")
        case .advanced: L("Advanced Settings")
        }
    }

    var symbol: String {
        switch self {
        case .programs: "macwindow"
        case .components: "shippingbox"
        case .advanced: "slider.horizontal.3"
        }
    }
}

private struct EnvironmentLink: View {
    @Environment(AppState.self) private var state
    let page: EnvironmentPage
    var detail: String?
    var value: String?

    var body: some View {
        Button { state.environmentPage = page } label: {
            SettingsRowLabel(title: page.title, symbol: page.symbol, detail: detail, value: value)
        }
        .buttonStyle(.plain)
    }
}

private struct EnvironmentDetail: View {
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    let page: EnvironmentPage

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(L("Overview"), systemImage: "chevron.left") { dismiss() }
                Text(page.title).peatHeading()
                Text(verbatim: bottle.name).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if page == .advanced {
                    Text(L("Changes save automatically")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20).padding(.top, 16)
            switch page {
            case .programs: BottleView(bottle: bottle)
            case .components: WindowsComponentsPage(bottle: bottle)
            case .advanced: AdvancedEnvironmentSettings(bottle: bottle)
            }
        }
        .background(PeatTheme.ground.ignoresSafeArea())
        .navigationBarBackButtonHidden()
        .background { PageCancelShortcut { dismiss() } }
    }
}
