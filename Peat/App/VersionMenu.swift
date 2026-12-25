import PeatKit
import SwiftUI

/// A checked row changes a selection. The same list in Engines settings only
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
            Menu {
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
            } label: {
                Text(verbatim: select == nil ? L("Other versions…") : (menu.exactChoice(for: id)?.revisionLabel ?? id))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .disabled(state.busy)
        }
    }
}

struct RendererVersionMenu: View {
    @Environment(AppState.self) private var state
    let groups: [RendererVersionGroup]
    let selection: Renderer?
    let pins: [String: String]
    let isGame: Bool
    let select: (RendererPackage, RendererPreference.Version) -> Void

    var body: some View {
        Menu(L("Choose version…")) {
            ForEach(groups) { group in
                Section(group.name) {
                    ForEach(group.versions) { package in
                        RendererMenuOption(title: versionTitle(package), selected: selectedID(in: group) == package.id) {
                            let recommended = package.id == group.recommendedID
                            select(package, recommended ? .recommended : .pinned(package.id))
                        }
                    }
                }
            }
        }
    }

    private func selectedID(in group: RendererVersionGroup) -> String? {
        // A game has one override. Environments may pin several renderers at once.
        if isGame, selection != group.id { return nil }
        if let pin = pins[group.id.rawValue] { return pin }
        return selection == group.id ? group.defaultInstalledID : nil
    }

    private func versionTitle(_ package: RendererPackage) -> String {
        var parts = [package.version]
        if package.isStandard { parts.append(L("Recommended")) }
        if package.mode.experimentalDownloadDetail != nil { parts.append(L("Experimental")) }
        if package.isCustom { parts += [L("Custom"), package.id] }
        if !state.installedRendererIDs.contains(package.id) {
            let bytes = ByteCountFormatter.string(fromByteCount: Int64(package.downloadBytes), countStyle: .file)
            parts.append(package.downloadBytes > 0 ? "\(L("Download")) \(bytes)" : L("Download"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Engines Settings downloads extra versions without changing any selection.
struct RendererDownloadMenu: View {
    @Environment(AppState.self) private var state
    let versions: [RendererPackage]
    let compatibility: [String: String]

    var body: some View {
        Menu(L("Other versions…")) {
            Section(L("Download only")) {
                ForEach(versions) { package in
                    let installed = state.installedRendererIDs.contains(package.id)
                    VersionRow(title: [package.displayName, compatibility[package.id]].compactMap { $0 }.joined(separator: " · "),
                               recommended: package.id == versions.first?.id, selected: false,
                               installed: installed, bytes: package.downloadBytes) {
                        state.downloadRenderer(package)
                    }
                    .disabled(installed)
                }
            }
        }
        .disabled(state.busy)
    }
}
