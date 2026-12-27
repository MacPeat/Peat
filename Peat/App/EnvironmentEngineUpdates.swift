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

/// Keep the scope beside the control and the update status inside it. When a
/// translated status won't fit, keep its icon and the whole accessible value.
struct VersionMenuLabel: View {
    let value: String
    var note: String?
    var kept = false
    var engine: EngineLabel?

    var body: some View {
        HStack(spacing: 9) {
            if let engine, let revision = engine.revision {
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: value).fixedSize()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: engine.name).lineLimit(1).minimumScaleFactor(0.8)
                        Text(verbatim: revision).font(.caption).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .layoutPriority(1)
            } else {
                Text(verbatim: value).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            }
            Spacer(minLength: 0)
            if let note {
                let icon = kept ? "checkmark" : "arrow.up.circle"
                ViewThatFits(in: .horizontal) {
                    Label(note, systemImage: icon).labelStyle(.titleAndIcon).fixedSize()
                    Image(systemName: icon)
                }
                .font(.callout)
                .foregroundStyle(kept ? PeatTheme.muted : PeatTheme.accent)
            }
            Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
        }
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: 24)
        .contentShape(Rectangle())
    }
}

extension View {
    func versionMenu(_ title: String, value: String, note: String? = nil) -> some View {
        let detail = [value, note].compactMap { $0 }.joined(separator: ", ")
        return menuStyle(.button).buttonStyle(.bordered).buttonSizing(.flexible).menuIndicator(.hidden)
            .accessibilityLabel(title)
            .accessibilityValue(detail)
            .help([title, detail].joined(separator: "\n"))
    }
}

struct VersionSettingsRow<Content: View>: View {
    let title: String
    var symbol = "square.3.layers.3d"
    let detail: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 10) {
            SettingsRowLabel(title: title, symbol: symbol, detail: detail, showsChevron: false)
            content.frame(minWidth: 212, idealWidth: 355, maxWidth: 355)
        }
    }
}

struct ReviewUpdateButton: View {
    let version: String
    let review: () -> Void

    var body: some View {
        Button(action: review) {
            Label(L("Review Update…"), systemImage: "arrow.up.circle")
            Text(verbatim: version)
        }
    }
}

struct EnvironmentEnginePicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    var isGame = false
    @State private var choosing = false
    @State private var transition: AppState.EngineTransition?

    var body: some View {
        let id = bottle.settings.engineID
        if let menu = state.engineMenu(currentID: id) {
            Group {
                if isGame {
                    picker(menu)
                } else {
                    VersionSettingsRow(title: L("Engine"), symbol: "gearshape.2", detail: state.engineScope(in: bottle)) {
                        picker(menu)
                    }
                }
            }
            .disabled(state.busy)
            .sheet(isPresented: $choosing) { ChangeEngineSheet(menu: menu, bottleName: bottle.name) }
            .sheet(item: $transition) { EngineTransitionSheet(transition: $0) }
        } else {
            Text(verbatim: id).foregroundStyle(.secondary)
        }
    }

    private func picker(_ menu: EngineMenu) -> some View {
        let id = bottle.settings.engineID
        let kept = bottle.settings.engineVersionPinned
        let offer = menu.proposedUpdate(for: bottle.settings)
        let value = (menu.current?.missing == true ? menu.assignmentLabel : menu.versionLabel) ?? id
        let scope = L10n.format("Engine for the entire “%@” environment", bottle.name)
        let note = kept ? L("Keeping this version") : offer.map { L10n.format("%@ available", $0.revisionLabel ?? $0.displayName) }
        let versions = menu.versions(for: id)
        return Menu {
            Section(scope) {
                if let offer {
                    ReviewUpdateButton(version: offer.displayName) {
                        transition = .init(bottleName: bottle.name, targetID: offer.id, updateFromID: id)
                    }
                    Divider()
                }
                if let current = menu.current, current.missing {
                    Button(L("Install Again")) { state.reinstallEngine(id) }.disabled(!current.supported)
                }
                if versions.count > 1 {
                    Menu(L("Choose Version")) {
                        ForEach(versions) { choice in
                            let label = choice.displayName
                            RendererMenuOption(title: choice.installed ? label : "\(label) · \(choice.statusLabel)",
                                               selected: choice.id == id) {
                                if choice.id != id {
                                    transition = .init(bottleName: bottle.name, targetID: choice.id,
                                                       updateFromID: choice.id == offer?.id ? id : nil)
                                }
                            }
                            .disabled(choice.requiresNewEnvironment || !choice.selectable)
                        }
                    }
                }
                Button(L("Change Engine…")) { choosing = true }.disabled(menu.groups.isEmpty)
                Divider()
                Toggle(isOn: Binding(get: { kept }, set: { state.setEnginePinned($0, for: bottle) })) {
                    Text(L("Keep This Version"))
                    Text(L("Includes renderer versions in this environment."))
                }
            }
        } label: {
            VersionMenuLabel(value: value, note: note, kept: kept,
                             engine: menu.current?.missing == true ? nil : menu.currentLabel)
        }
        .versionMenu(scope, value: value, note: note)
    }
}
