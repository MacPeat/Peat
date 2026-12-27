import PeatKit
import SwiftUI

extension EngineChoice {
    var statusLabel: String {
        if missing { return L("Missing") }
        if installed { return L("Installed") }
        guard downloadBytes > 0 else { return L("Download") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(downloadBytes), countStyle: .file)
        return "\(L("Download")) · \(size)"
    }
}

/// One choice per Wine distribution and translator. Changing the revision
/// stays within that combination.
struct EngineChooser: View {
    let menu: EngineMenu
    let selected: EngineChoice
    let select: @MainActor @Sendable (String) -> Void

    var body: some View {
        let versions = menu.versions(for: selected.id)
        if let recommended = versions.first {
            let label = selected.label
            VStack(alignment: .leading, spacing: 10) {
                Picker(L("Engine"), selection: Binding(get: { recommended.id }, set: { id in
                    if id != recommended.id { select(id) }
                })) {
                    ForEach(menu.options) { option in
                        Text(verbatim: option.label.name).tag(option.id)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityValue(label.name)
                if versions.count > 1 {
                    HStack(spacing: 8) {
                        Text(L("Version"))
                        EngineVersionMenu(menu: menu, id: selected.id, select: select)
                            .accessibilityLabel(L("Version"))
                            .accessibilityValue(label.revision ?? selected.id)
                    }
                }
                Text(verbatim: details(label, hasVersions: versions.count > 1))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func details(_ label: EngineLabel, hasVersions: Bool) -> String {
        var labels = [String]()
        if let version = label.version { labels.append(version) }
        if !hasVersions, let revision = label.revision { labels.append(revision) }
        if menu.isHistorical(selected.id) { labels.append(L("Previous build")) }
        if selected.custom {
            labels.append(selected.requiresRosetta ? "Rosetta" : selected.arch == "arm64" ? L("Native Apple silicon") : "x86_64")
            labels.append(L("Custom"))
        }
        if selected.channel == EngineChannels.preview { labels.append(L("Preview")) }
        if selected.channel == EngineChannels.beta { labels.append(L("Beta")) }
        if selected.id == menu.defaultID { labels.append(L("Default")) }
        labels.append(selected.statusLabel)
        return labels.joined(separator: " · ")
    }
}

extension EngineMenu {
    var assignmentLabel: String? {
        guard let buildLabel else { return nil }
        return current?.missing == true ? "\(buildLabel) · \(L("Missing"))" : buildLabel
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
                let name = pending.label.name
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
                        Text(L("This engine uses a different CPU architecture and needs a separate environment."))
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
