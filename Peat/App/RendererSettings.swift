import PeatKit
import Foundation

extension AppState {
    func rendererOverride(for item: LibraryItem) -> Renderer? {
        guard let bottle = bottles.first(where: { $0.name == item.windowsEnvironmentName }) else {
            return libraryOverrides[item.id]?.mode
        }
        return bottle.settings.graphics(for: item.id, legacy: libraryOverrides[item.id]).mode
    }

    /// Keep the renderer shown on Automatic in sync with the next Play. Use
    /// the actual installation, including a non-preferred copy of a store game.
    func rendererGame(for item: LibraryItem, in bottle: Bottle, inspectProgram: Bool = true) -> RendererGame {
        let entry = gameDB.entry(for: item)
        let settings = bottle.settings
        let legacy = libraryOverrides[item.id]
        let graphics = settings.graphics(for: item.id, legacy: legacy)
        var mode: Renderer?
        if entry?.nativeVulkan != true {
            let recipe = applicableRecipe(for: item)
            let applied = recipe.flatMap { !$0.isOptIn || settings.recipes.contains($0.id) ? $0.gameRenderer : nil }
            let pin = item.pinID.flatMap { id in settings.pins.first { $0.id == id }?.renderer }
            let decision = graphics.renderer(in: settings, entry: entry, recipe: applied, pin: pin)
            mode = decision.chosen
            if let engine = engines.first(where: { $0.id == settings.engineID }) {
                // A library-wide count must not recursively scan every installed
                // game's files on the main thread. Reuse known launch exceptions.
                mode = Renderer.direct3D12TakeOver(chosen: decision.chosen, requested: decision.request, gameOverride: graphics.mode,
                                                  row: entry?.effectiveRenderer(), environmentExplicit: settings.rendererExplicit,
                                                  nativeVulkan: false, engine: engine.selecting(bottle.rendererPackages)) {
                    inspectProgram ? self.programNeedsDirect3D12(item) : self.knownDirect3D12Requirement(item)
                } ?? decision.chosen
            }
        }
        return RendererGame(id: item.id, name: displayTitle(item), mode: mode, legacy: legacy)
    }

    func rendererGames(in bottle: Bottle) -> [RendererGame] {
        libraryInstallations.filter { $0.installed && $0.windowsEnvironmentName == bottle.name }
            .map { rendererGame(for: $0, in: bottle, inspectProgram: false) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func engineScope(in bottle: Bottle) -> String {
        let count = libraryInstallations.count { $0.installed && $0.windowsEnvironmentName == bottle.name }
        return count > 1 ? String(format: L("All %d games"), count) : L("Entire environment")
    }

    func setRendererOverride(_ renderer: Renderer?, for id: String, in name: String) {
        guard let bottle = bottles.first(where: { $0.name == name }) else { return }
        editGraphics(in: bottle) { settings in
            var game = settings.graphics(for: id, legacy: libraryOverrides[id])
            game.mode = renderer
            settings.setGraphics(game, for: id)
        }
    }

    func keepRenderer(_ keep: Bool, for mode: Renderer, current: String, in bottle: Bottle, game: RendererGame?) {
        editGraphics(in: bottle) { settings in
            if let game {
                settings.chooseGameVersion(current, for: mode, itemID: game.id, legacy: game.legacy, keep: keep)
            } else {
                settings.keepRenderer(keep, for: mode, current: current, legacy: libraryOverrides)
            }
        }
    }

    func editGraphics(in bottle: Bottle, edit: (inout BottleSettings) -> Void) {
        do {
            var current = try bottleStore.get(bottle.name)
            guard current.settings.hasSameEngineSelection(as: bottle.settings) else {
                throw PeatError.failed(L("Settings have changed. Close this review and check the new changes."))
            }
            try current.requireMetalVRStopped()
            edit(&current.settings)
            try current.save()
            refresh()
        } catch { fail(error, bottle: bottle) }
    }
}
