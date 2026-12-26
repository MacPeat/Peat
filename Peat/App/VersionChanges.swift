import PeatKit
import SwiftUI

/// The two reviews derive their rows from the same before/after settings that
/// will be saved. Group games by both versions, not just by renderer.
struct VersionChanges {
    struct Row: Identifiable {
        let name: String
        let from: String
        let to: String
        var detail: String = ""
        var id: [String] { [name, from, to, detail] }
    }

    var rows: [Row] = []
    var notes: [String] = []

    static func list(_ names: [String]) -> String {
        names.formatted(.list(type: .and).locale(Locale(identifier: L10n.currentLanguage.rawValue)))
    }

    mutating func addRenderer(_ mode: Renderer, name: String, from before: BottleSettings,
                              to after: BottleSettings, games: [RendererGame], packages: [RendererPackage],
                              onlyGame: RendererGame? = nil, includeHeld: Bool = false) {
        func version(_ id: String?) -> String {
            guard let id else { return L("Not installed") }
            guard let package = packages.first(where: { $0.id == id }) else { return id }
            return package.isCustom ? "\(package.version) · \(package.id)" : package.version
        }
        let old = before.defaultPackage(for: mode)
        let new = after.defaultPackage(for: mode)
        if let game = onlyGame {
            rows.append(Row(name: name, from: version(game.package(in: before)), to: version(game.package(in: after))))
            return
        }

        let users = games.filter { $0.mode == mode }
        let changed = users.filter { $0.package(in: before) != $0.package(in: after) }
        let unchanged = users.filter { $0.package(in: after) != new && $0.package(in: before) == $0.package(in: after) }
        if old != new && !changed.contains(where: { $0.package(in: before) == old && $0.package(in: after) == new }) {
            rows.append(Row(name: name, from: version(old), to: version(new), detail: L("Environment default")))
        }
        let grouped = Dictionary(grouping: changed) { [version($0.package(in: before)), version($0.package(in: after))] }
        for pair in grouped.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let names = Self.list(grouped[pair, default: []].map(\.name))
            rows.append(Row(name: name, from: pair[0], to: pair[1], detail: names))
        }
        guard old != new || !changed.isEmpty || includeHeld else { return }
        if includeHeld, old == new, let old, before.rendererPackages[mode.rawValue] != nil {
            notes.append(L10n.format("%@ stays at %@.", name, version(old)))
        }
        let kept = Dictionary(grouping: unchanged) { version($0.package(in: after)) }
        for build in kept.keys.sorted() {
            let names = Self.list(kept[build, default: []].map(\.name))
            notes.append(L10n.format("%@ will still use %@ %@.", names, name, build))
        }
    }
}

struct VersionChangesView: View {
    let changes: VersionChanges

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PreferenceGroup {
                ForEach(changes.rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(row.name).fontWeight(.medium)
                            Spacer(minLength: 10)
                            Text(verbatim: row.from).foregroundStyle(PeatTheme.muted)
                            if row.from == row.to {
                                Text(L("· Unchanged")).foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                                Text(verbatim: row.to).fontWeight(.medium).foregroundStyle(PeatTheme.accent)
                            }
                        }
                        if !row.detail.isEmpty { Text(row.detail).foregroundStyle(PeatTheme.muted).font(.callout) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                    if row.id != changes.rows.last?.id { Divider() }
                }
            }
            ForEach(changes.notes, id: \.self) { note in
                Text(note).foregroundStyle(PeatTheme.muted).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Keep the confirmation buttons reachable with long game lists, expanded
/// release notes, or a translated sheet on a small display.
struct ReviewContent<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(maxHeight: 390)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RendererReviewSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let change: RendererChange

    private var name: String { change.rendererName }
    private var manual: Bool { change.action != .update }
    private var count: Int { change.affected.count }
    private var description: String {
        if let game = change.game { return L10n.format("Only %@ will change.", game.name) }
        if count == 0 { return L("Only the environment default will change.") }
        if count == 1 { return L10n.format("This changes %@ for one game in “%@”.", name, change.before.name) }
        return String(format: L("This changes %@ for %d games in “%@”."), name, count, change.before.name)
    }
    private var confirm: String {
        if change.game != nil { return manual ? L("Change Version") : L("Update This Game") }
        if manual { return L("Change Default") }
        if count == 0 { return L("Update Default") }
        return count == 1 ? L("Update 1 Game") : String(format: L("Update %d Games"), count)
    }
    private var changes: VersionChanges {
        var result = VersionChanges()
        let settings = change.before.settings
        result.addRenderer(change.package.mode, name: name, from: settings, to: change.after, games: change.games,
                           packages: state.rendererPackages, onlyGame: change.game)
        let engine = state.engineMenu(currentID: settings.engineID)?.versionLabel ?? settings.engineID
        result.rows.append(.init(name: L("Engine"), from: engine, to: engine))
        return result
    }

    var body: some View {
        let stale = !state.isCurrent(change)
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 5) {
                Text(manual ? L10n.format("Change %@ Version", name) : L("Review Renderer Update"))
                    .peatHeading(PeatTheme.heading)
                Text(description).foregroundStyle(PeatTheme.muted).fixedSize(horizontal: false, vertical: true)
            }
            ReviewContent {
                VersionChangesView(changes: changes)
            }
            if !state.installedRendererIDs.contains(change.package.id) {
                let size = ByteCountFormatter.string(fromByteCount: Int64(change.package.downloadBytes), countStyle: .file)
                Label("\(L("Download")) · \(size)", systemImage: "arrow.down.circle")
                    .font(.callout).foregroundStyle(PeatTheme.muted)
            }
            if stale {
                Label(L("Settings have changed. Close this review and check the new changes."), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(PeatTheme.warning)
            }
            HStack(spacing: 10) {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirm) {
                    state.applyRendererChange(change)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .peatProminentButton()
                .disabled(state.busy || stale)
            }
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
        .presentationBackground(PeatTheme.ground)
    }
}
