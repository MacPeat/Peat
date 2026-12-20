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
            Picker(L("CPU translation"), selection: Binding(get: { selected.id }, set: select)) {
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
        if let group = menu.group(for: selected.id) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(L("Engine"), selection: Binding(
                    get: { group.id },
                    set: { id in
                        let next = menu.groups.first { $0.id == id }
                        if let choice = next?.preferred(arch: menu.current?.arch) { select(choice.id) }
                    }
                )) {
                    ForEach(menu.groups) { option in
                        Text(verbatim: option.name).tag(option.id)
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
        if let version = group.version { labels.append(version) }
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
    let engineID: String
    let bottleName: String
    @State private var choosing = false

    var body: some View {
        let menu = state.engineMenu(currentID: engineID)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: menu?.assignmentLabel ?? engineID)
                    .lineLimit(2)
                Spacer()
                Button(L("Change…")) { choosing = true }
                    .disabled(state.busy || menu?.groups.isEmpty != false)
                if let current = menu?.current, current.missing {
                    Button(L("Install again")) { state.reinstallEngine(engineID) }
                        .disabled(state.busy || !current.supported)
                }
            }
            Text(L("Changing the engine affects every program in this environment. You’ll review the switch before anything changes."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $choosing) {
            if let menu {
                ChangeEngineSheet(menu: menu, bottleName: bottleName)
            }
        }
    }
}

extension EngineMenu {
    var assignmentLabel: String? {
        guard let current, let currentName else { return nil }
        var labels = [currentName]
        if let group = group(for: current.id) {
            if let version = group.version { labels.append(version) }
            if group.variants.count > 1 { labels.append(current.cpuName) }
        } else if !current.custom, current.arch != nil {
            labels.append(L("Previous build"))
        }
        if current.missing { labels.append(L("Missing")) }
        return labels.joined(separator: " · ")
    }
}

private struct ChangeEngineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var state
    let menu: EngineMenu
    let bottleName: String
    @State private var draftID: String?
    @State private var pending: EngineChoice?

    var body: some View {
        if let pending {
            if pending.requiresNewEnvironment {
                let name = menu.group(for: pending.id)?.name ?? pending.displayName
                CreateBottleSheet(engineID: pending.id, suggestedName: state.availableEnvironmentName(bottleName + " - " + name),
                                  sourceEnvironment: bottleName)
            } else {
                EngineTransitionSheet(transition: .init(bottleName: bottleName, targetID: pending.id))
            }
        } else {
            let selected = menu.choice(for: draftID ?? menu.current?.id) ?? menu.choice(for: menu.defaultID)
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Choose an engine")).font(.title2.bold())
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
                    Button(selected?.requiresNewEnvironment == true ? L("New environment…") : L("Review switch…")) {
                        pending = selected
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.busy || selected == nil || selected?.id == menu.current?.id)
                }
            }
            .padding(22)
            .frame(width: 460)
        }
    }
}
