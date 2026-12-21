import PeatKit
import SwiftUI

/// A checked row changes a selection. The same list in Engine settings only
/// downloads files, so already installed rows there have no action.
private struct VersionRow: View {
    let title: String
    let recommended: Bool
    let selected: Bool
    let installed: Bool
    let bytes: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if selected {
                Label(label, systemImage: "checkmark")
            } else {
                Text(verbatim: label)
            }
        }
    }

    private var label: String {
        var parts = [String]()
        if recommended { parts.append(L("Recommended")) }
        parts.append(title)
        if installed {
            parts.append(L("Installed"))
        } else {
            let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            parts.append(bytes > 0 ? "\(L("Download")) \(size)" : L("Download"))
        }
        return parts.joined(separator: " · ")
    }
}

struct EngineVersionMenu: View {
    @Environment(AppState.self) private var state
    let menu: EngineMenu
    let id: String
    var select: ((String) -> Void)?

    var body: some View {
        let versions = menu.versions(for: id)
        if versions.count > 1, let family = menu.familyGroup(for: id) {
            Menu(L("Choose version…")) {
                Section(select == nil ? L("Download only") : L("This environment")) {
                    ForEach(versions) { choice in
                        let installed = state.engines.contains { $0.id == choice.id && $0.isComplete }
                        VersionRow(title: "\(family.name) \(choice.revisionLabel ?? choice.id)",
                                   recommended: choice.id == versions.first?.id,
                                   selected: select != nil && id == choice.id,
                                   installed: installed, bytes: choice.downloadBytes) {
                            if let select {
                                select(choice.id)
                            } else if let manifest = AppState.knownManifests.first(where: { $0.id == choice.id }) {
                                state.downloadEngine(manifest)
                            }
                        }
                        .disabled(select == nil && installed)
                    }
                }
            }
            .disabled(state.busy)
        }
    }
}

struct RendererVersionMenu: View {
    @Environment(AppState.self) private var state
    let versions: [RendererPackage]
    var pins: [String: String] = [:]
    var scope: String?
    var hosts: [String: String] = [:]
    var select: ((RendererPackage) -> Void)?

    var body: some View {
        if versions.count > 1 {
            Menu(L("Choose version…")) {
                Section(scope ?? L("Download only")) {
                    ForEach(versions) { package in
                        let installed = state.installedRendererIDs.contains(package.id)
                        let selectedID = pins[package.mode.rawValue]
                        let preferred = versions.first { $0.mode == package.mode && !$0.isCustom }
                        let recommended = preferred?.id == package.id
                        let label = package.isCustom ? "\(L("Custom")) · \(package.id)" : hosts[package.id]
                        VersionRow(title: [package.displayName, label].compactMap { $0 }.joined(separator: " · "),
                                   recommended: recommended,
                                   selected: select != nil && (selectedID.map { $0 == package.id } ?? recommended),
                                   installed: installed, bytes: package.downloadBytes) {
                            if let select { select(package) }
                            else { state.downloadRenderer(package) }
                        }
                        .disabled(select == nil && installed)
                    }
                }
            }
            .disabled(state.busy)
        }
    }
}

struct EngineDownloadVersions: View {
    @Environment(AppState.self) private var state
    let id: String

    var body: some View {
        if let menu = state.engineMenu() {
            EngineVersionMenu(menu: menu, id: id)
                .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
        }
    }
}
