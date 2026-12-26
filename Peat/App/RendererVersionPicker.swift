import PeatKit
import SwiftUI

struct EnvironmentRendererVersions: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle

    var body: some View {
        if let engine = state.engines.first(where: { $0.id == bottle.settings.engineID }),
           engine.manifest.family == .wine {
            let games = state.rendererGames(in: bottle)
            let groups = engine.manifest.rendererVersionGroups(in: state.rendererPackages, installed: state.installedRendererIDs)
                .filter { group in
                    group.versions.count > 1 || games.contains { $0.mode == group.id }
                        || bottle.settings.rendererPackages[group.id.rawValue] != nil
                }
            if !groups.isEmpty {
                PreferenceSection(title: L("Renderer Versions")) {
                    ForEach(groups) { group in
                        let users = games.filter { $0.mode == group.id }
                        let detail = users.count == 1 ? L("1 game") : String(format: L("%d games"), users.count)
                        VStack(spacing: 0) {
                            if group.id != groups.first?.id { Divider() }
                            VersionSettingsRow(title: group.name, detail: detail) {
                                RendererVersionPicker(bottle: bottle, engine: engine, group: group, games: users)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct GameRendererPicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    let engine: InstalledEngine
    let item: LibraryItem

    var body: some View {
        let game = state.rendererGame(for: item, in: bottle)
        let groups = engine.manifest.rendererVersionGroups(in: state.rendererPackages, installed: state.installedRendererIDs)
        RendererVersionPicker(bottle: bottle, engine: engine, group: groups.first { $0.id == game.mode },
                              games: [game], game: game)
    }
}

/// The source of the menu determines scope. A player never has to select a
/// scope a second time in the sheet.
private struct RendererVersionPicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    let engine: InstalledEngine
    let group: RendererVersionGroup?
    let games: [RendererGame]
    var game: RendererGame?
    @State private var review: RendererChange?

    private var mode: Renderer { game?.mode ?? group?.id ?? bottle.settings.renderer }
    private var graphics: GameGraphics? { game?.graphics(in: bottle.settings) }
    private var choice: RendererPreference.Version? { graphics?.versions[mode.rawValue] }
    private var kept: Bool {
        game == nil ? bottle.settings.rendererPackages[mode.rawValue] != nil : choice?.isKept == true
    }
    private var defaultID: String? { bottle.settings.defaultPackage(for: mode) ?? group?.defaultInstalledID }
    private var currentID: String? { game?.package(in: bottle.settings) ?? defaultID }
    private var scope: String {
        if let game { return L10n.format("Renderer for %@", game.name) }
        return L10n.format("%@ in the “%@” environment", engine.manifest.rendererTypeName(mode), bottle.name)
    }

    private func version(_ id: String) -> String {
        group?.versions.first { $0.id == id }?.version ?? id
    }

    private var value: String {
        let name = engine.manifest.rendererTypeName(mode)
        let detail: String
        if let id = currentID {
            let label = state.installedRendererIDs.contains(id) && group?.versions.contains(where: { $0.id == id }) == true
                ? version(id) : "\(version(id)) · \(L("Unavailable"))"
            detail = game == nil ? label : "\(name) \(label)"
        } else {
            detail = game == nil ? L("Not installed") : name
        }
        return game != nil && graphics?.mode == nil ? L10n.format("Automatic · %@", detail) : detail
    }

    private func change(_ action: RendererChange.Action) -> RendererChange? {
        guard let group else { return nil }
        return RendererChange(in: bottle, group: group, games: games, game: game, action: action, store: state.rendererStore)
    }

    var body: some View {
        let offer = change(.update)
        let note = kept ? L("Keeping this version") : offer == nil ? nil : L("Update available")
        Menu {
            Section(scope) {
                if let offer {
                    ReviewUpdateButton(version: offer.package.version) { review = offer }
                    Divider()
                }
                if let game {
                    GameRendererChoices(bottle: bottle, engine: engine, game: game)
                }
                if let group {
                    if game != nil { Divider() }
                    if group.versions.count > 1 || choice != nil || currentID == nil || !state.installedRendererIDs.contains(currentID ?? "") {
                        Menu(L("Choose Version")) { versions(group) }
                    }
                    if let id = currentID {
                        Toggle(L("Keep This Version"), isOn: Binding(get: { kept }, set: {
                            state.keepRenderer($0, for: mode, current: id, in: bottle, game: game)
                        }))
                    }
                    if bottle.settings.engineVersionPinned {
                        Text(L("Updates are off for this engine."))
                    } else if game != nil, bottle.settings.rendererPackages[mode.rawValue] != nil {
                        Text(L("Updates are off for this renderer in Environment Settings."))
                    }
                } else if let game, let id = choice?.packageID {
                    Divider()
                    Button(L("Use Environment Default")) {
                        state.editGraphics(in: bottle) {
                            $0.chooseGameVersion(nil, for: mode, itemID: game.id, legacy: game.legacy)
                        }
                    }
                    Text(L10n.format("%@ is unavailable for this engine.", id))
                }
            }
        } label: {
            VersionMenuLabel(value: value, note: note, kept: kept)
        }
        .versionMenu(scope, value: value, note: note)
        .disabled(state.busy)
        .sheet(item: $review) { RendererReviewSheet(change: $0) }
    }

    @ViewBuilder private func versions(_ group: RendererVersionGroup) -> some View {
        if let game {
            let label = defaultID.map { L10n.format("Use Environment Default · %@", version($0)) } ?? L("Use Environment Default")
            RendererMenuOption(title: label, selected: choice == nil) {
                if let plan = change(.inherit) {
                    select(plan)
                } else if choice != nil {
                    state.editGraphics(in: bottle) {
                        $0.chooseGameVersion(nil, for: mode, itemID: game.id, legacy: game.legacy)
                    }
                }
            }
            Divider()
        }
        ForEach(group.versions) { package in
            let selected = game == nil ? currentID == package.id : choice?.packageID == package.id
            RendererMenuOption(title: state.rendererVersionTitle(package), selected: selected) {
                if !selected, let plan = change(.choose(package.id)) { select(plan) }
            }
        }
    }

    private func select(_ plan: RendererChange) {
        if game != nil && state.installedRendererIDs.contains(plan.package.id) {
            state.applyRendererChange(plan)
        } else {
            review = plan
        }
    }
}

private struct GameRendererChoices: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle
    let engine: InstalledEngine
    let game: RendererGame

    var body: some View {
        let graphics = game.graphics(in: bottle.settings)
        let options = engine.selecting(bottle.applying(graphics).rendererPackages).graphicsChoices
        RendererMenuOption(title: L("Automatic"), selected: graphics.mode == nil) {
            if graphics.mode != nil { state.setRendererOverride(nil, for: game.id, in: bottle.name) }
        }
        Divider()
        ForEach(options.filter { $0.download == nil }) { option in
            row(option, graphics: graphics)
        }
        let downloads = options.filter { $0.download != nil }
        if !downloads.isEmpty {
            Section(L("Download & use")) {
                ForEach(downloads) { option in row(option, graphics: graphics) }
            }
        }
    }

    private func row(_ option: GraphicsChoice, graphics: GameGraphics) -> some View {
        let id = bottle.settings.package(for: option.mode, game: graphics)
        let name = engine.manifest.rendererTypeName(option.mode)
        let version = state.rendererPackages.first { $0.id == id }?.version ?? option.download?.version
        let title = [name, version].compactMap { $0 }.joined(separator: "  ·  ")
        return RendererMenuOption(title: title, selected: graphics.mode == option.mode) {
            let apply: @MainActor @Sendable () -> Void = {
                state.editGraphics(in: bottle) { settings in
                    var next = graphics
                    next.mode = option.mode
                    if let id = option.requiredPin { next.versions[option.mode.rawValue] = .selected(id) }
                    settings.setGraphics(next, for: game.id)
                }
            }
            if let package = option.download { state.downloadRenderer(package, onInstalled: apply) }
            else if graphics.mode != option.mode { apply() }
        }
    }
}
