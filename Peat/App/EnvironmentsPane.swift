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
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(L("Environments")).font(.title2.bold())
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
                        .background(PeatTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(24)
                .frame(maxWidth: 820)
            }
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
                    .font(.title).foregroundStyle(PeatTheme.accent)
                    .frame(width: 44, height: 44)
                    .background(PeatTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                EnvironmentIdentity(bottle: bottle)
                Spacer()
                if deleting {
                    Text(L("deleting…")).foregroundStyle(.secondary)
                } else {
                    EnvironmentActions(bottle: bottle, pendingDelete: $pendingDelete)
                }
            }
            EnvironmentGroup {
                EnvironmentEngineRow(bottle: bottle)
                Divider()
                HStack {
                    EnvironmentLabel(title: L("Renderer"), symbol: "square.3.layers.3d")
                    Spacer(minLength: 16)
                    GraphicsModePicker(bottle: bottle)
                }.frame(minHeight: 52)
                Divider()
                EnvironmentLink(page: .components, value: String(format: L("%d installed"), installedComponents))
            }
            .disabled(deleting)
            EnvironmentGroup {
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
        let footprint = LibraryIndex.footprint(of: bottle.name, items: state.libraryItems,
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
                        Text(verbatim: bottle.name).font(.title3.bold()).lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 340, alignment: .leading)
                    .help(bottle.name)
                    .accessibilityLabel(L("Environment")).accessibilityValue(bottle.name)
                } else {
                    Text(verbatim: bottle.name).font(.title3.bold()).lineLimit(1)
                }
                if bottle.isLinkedToHighball {
                    Label(L("Linked to Highball"), systemImage: "link")
                        .font(.caption).foregroundStyle(.secondary)
                        .help(L("Windows programs, updates, uninstalls and sign-ins are shared with Highball."))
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
            Button(L("Duplicate Environment…"), systemImage: "plus.square.on.square") { pending = .duplicate }
                .disabled(state.busy)
            Button(L("Repair Environment…"), systemImage: "wrench.and.screwdriver") { pending = .repair }
                .disabled(state.busy || missing)
            Button(L("Stop All Processes…"), systemImage: "stop.circle") { pending = .stop }
                .disabled(state.busy || missing)
            Divider()
            Button(bottle.isLinkedToHighball ? L("Remove Link…") : L("Delete Environment…"),
                   systemImage: bottle.isLinkedToHighball ? "link.badge.minus" : "trash", role: .destructive) {
                pendingDelete = bottle.name
            }
                .disabled(state.busy)
        }
        .fixedSize()
        .accessibilityLabel(String(format: L("Actions for %@"), bottle.name))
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

private struct EnvironmentGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 16)
            .background(PeatTheme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(PeatTheme.cardStroke).allowsHitTesting(false) }
    }
}

private struct EnvironmentLabel: View {
    let title: String
    let symbol: String
    var detail: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(PeatTheme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct EnvironmentEngineRow: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    @State private var choosing = false

    var body: some View {
        let id = bottle.settings.engineID
        let menu = state.engineMenu(currentID: id)
        HStack {
            Button { choosing = true } label: {
                HStack(spacing: 10) {
                    EnvironmentLabel(title: L("Engine"), symbol: "gearshape.2")
                    Spacer()
                    Text(verbatim: menu?.assignmentLabel ?? id).foregroundStyle(PeatTheme.accent).lineLimit(2)
                    if bottle.settings.engineVersionPinned {
                        Text(L("Pinned")).font(.caption).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.busy || menu?.groups.isEmpty != false)
            .help(L("Changing the engine affects every program in this environment. You’ll review the switch before anything changes."))
            if let current = menu?.current, current.missing {
                Button(L("Install again")) { state.reinstallEngine(id) }
                    .disabled(state.busy || !current.supported)
            }
        }
        .sheet(isPresented: $choosing) {
            if let menu { ChangeEngineSheet(menu: menu, bottleName: bottle.name) }
        }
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
            HStack(spacing: 10) {
                EnvironmentLabel(title: page.title, symbol: page.symbol, detail: detail)
                Spacer()
                if let value { Text(value).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.vertical, 9)
            .frame(minHeight: detail == nil ? 52 : 60)
            .contentShape(Rectangle())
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
                Text(page.title).font(.title3.bold())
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
        .navigationBarBackButtonHidden()
        .background { PageCancelShortcut { dismiss() } }
    }
}
