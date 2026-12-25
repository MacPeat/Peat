import PeatKit
import SwiftUI

extension EngineChoice {
    var cpuName: String {
        if requiresRosetta { return "Rosetta" }
        if arch == "arm64", !custom { return "FEX" }
        return arch == "arm64" ? L("Native Apple silicon") : "x86_64"
    }

    var statusLabel: String {
        if missing { return L("Missing") }
        if installed { return L("Installed") }
        guard downloadBytes > 0 else { return L("Download") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(downloadBytes), countStyle: .file)
        return "\(L("Download")) · \(size)"
    }
}

struct EngineCPUChooser: View {
    let group: EngineMenu.Group
    let selected: EngineChoice
    let select: @MainActor @Sendable (String) -> Void

    var body: some View {
        if group.variants.count > 1 {
            Picker(L("CPU translation"), selection: Binding(get: { group.preferred(arch: selected.arch)?.id ?? selected.id }, set: select)) {
                ForEach(group.variants) { variant in
                    Text(verbatim: variant.cpuName).tag(variant.id)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

/// One row per product. The concrete profile is resolved only after choosing
/// the CPU variant, independently of any graphics package.
struct EngineChooser: View {
    let menu: EngineMenu
    let selected: EngineChoice
    let select: @MainActor @Sendable (String) -> Void

    var body: some View {
        if let group = menu.familyGroup(for: selected.id) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(L("Engine"))
                    Menu {
                        ForEach(menu.groups) { option in
                            Button {
                                if option.id != group.id, let next = option.preferred(arch: menu.current?.arch) {
                                    select(next.id)
                                }
                            } label: {
                                if option.id == group.id { Label(option.name, systemImage: "checkmark") }
                                else { Text(verbatim: option.name) }
                            }
                        }
                    } label: {
                        Text(verbatim: group.name)
                    }
                    .accessibilityLabel(L("Engine"))
                    .accessibilityValue(group.name)
                    if menu.versions(for: selected.id).count > 1 {
                        Text(L("Version")).padding(.leading, 8)
                        EngineVersionMenu(menu: menu, id: selected.id, select: select)
                            .accessibilityLabel(L("Version"))
                            .accessibilityValue(selected.revisionLabel ?? selected.id)
                    }
                }
                EngineCPUChooser(group: group, selected: selected, select: select)
                Text(verbatim: details(group))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func details(_ group: EngineMenu.Group) -> String {
        var labels = [String]()
        if let version = group.version, menu.group(for: selected.id) != nil { labels.append(version) }
        if menu.versions(for: selected.id).count == 1, let revision = selected.revisionLabel { labels.append(revision) }
        if menu.isHistorical(selected.id) {
            labels.append(L("Previous build"))
        }
        if group.variants.count == 1, group.name != selected.cpuName { labels.append(selected.cpuName) }
        if selected.custom { labels.append(L("Custom")) }
        if selected.channel == EngineChannels.preview { labels.append(L("Preview")) }
        if selected.channel == EngineChannels.beta { labels.append(L("Beta")) }
        if selected.id == menu.defaultID { labels.append(L("Default")) }
        labels.append(selected.statusLabel)
        return labels.joined(separator: " · ")
    }
}

struct EnvironmentEnginePicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    var isGame = false
    @State private var choosing = false

    var body: some View {
        let id = bottle.settings.engineID
        let menu = state.engineMenu(currentID: id)
        let warning = L("Changing the engine affects every program in this environment. You’ll review the switch before anything changes.")
        let name = menu?.assignmentLabel ?? id
        VStack(alignment: .leading, spacing: isGame ? 4 : 0) {
            if isGame {
                HStack(spacing: 12) {
                    Text(verbatim: name).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button(L("Change…")) { choosing = true }
                        .controlSize(.small).fixedSize()
                        .accessibilityLabel(L("Choose an engine"))
                        .accessibilityValue(name)
                        .disabled(state.busy || menu?.groups.isEmpty != false)
                        .help(warning)
                }
            } else {
                Button { choosing = true } label: {
                    SettingsRowLabel(title: L("Engine"), symbol: "gearshape.2", value: name, valueColor: PeatTheme.accent)
                }
                .buttonStyle(.plain)
                .disabled(state.busy || menu?.groups.isEmpty != false)
                .help(warning)
            }
            if let current = menu?.current, current.missing {
                Button(L("Install Again")) { state.reinstallEngine(id) }
                    .disabled(state.busy || !current.supported)
                    .frame(maxWidth: .infinity, alignment: isGame ? .leading : .trailing)
                    .padding(.bottom, isGame ? 0 : 8)
            } else if let menu {
                EnvironmentEngineUpdates(bottle: bottle, menu: menu)
                    .padding(.leading, isGame ? 0 : 30)
                    .padding(.bottom, isGame ? 0 : 12)
            }
            if isGame {
                Text(warning).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $choosing) {
            if let menu { ChangeEngineSheet(menu: menu, bottleName: bottle.name) }
        }
    }
}

extension EngineMenu {
    var assignmentLabel: String? {
        guard let buildLabel else { return nil }
        return current?.missing == true ? "\(buildLabel) · \(L("Missing"))" : buildLabel
    }

    var buildLabel: String? {
        guard let current, let currentName else { return nil }
        var labels = [currentName]
        if let group = group(for: current.id) {
            if let version = group.version { labels.append(version) }
            if group.variants.count > 1 { labels.append(current.cpuName) }
        }
        if let revision = current.revisionLabel { labels.append(revision) }
        return labels.joined(separator: " · ")
    }
}

struct ChangeEngineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var state
    let menu: EngineMenu
    let bottleName: String
    @State private var draftID: String?
    @State private var pending: EngineChoice?

    var body: some View {
        if let pending {
            if pending.requiresNewEnvironment {
                let name = menu.familyGroup(for: pending.id)?.name ?? pending.displayName
                CreateBottleSheet(engineID: pending.id, suggestedName: state.availableEnvironmentName(bottleName + " - " + name),
                                  sourceEnvironment: bottleName)
            } else {
                EngineTransitionSheet(transition: .init(bottleName: bottleName, targetID: pending.id))
            }
        } else {
            let selected = menu.exactChoice(for: draftID ?? menu.current?.id)
                ?? menu.choice(for: menu.current?.id) ?? menu.choice(for: menu.defaultID)
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Choose an engine")).peatHeading(PeatTheme.heading)
                if let current = menu.assignmentLabel {
                    Text(String(format: L("Currently using %@"), current)).foregroundStyle(.secondary)
                }
                if let selected {
                    EngineChooser(menu: menu, selected: selected) { draftID = $0 }
                    if selected.requiresNewEnvironment {
                        Text(L("Moving between FEX and Rosetta requires a separate environment."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    let review = selected?.requiresNewEnvironment == true ? L("New Environment…") : L("Review Switch…")
                    Button(review) { pending = selected }
                        .keyboardShortcut(.defaultAction)
                        .disabled(state.busy || selected == nil || selected?.id == menu.current?.id)
                }
            }
            .padding(22)
            .frame(width: 460)
            .presentationBackground(PeatTheme.ground)
        }
    }
}
