import PeatKit
import SwiftUI

/// Capture the original engine, affected installations and chosen versions
/// before showing the sheet. Download progress must not rewrite this review.
struct EngineReview {
    let source: Bottle
    let target: EngineManifest
    let games: [RendererGame]
    let setup: EngineRendererSetup
    let plan: EngineSwitchPlan
    let targetName: String
    let changes: VersionChanges
    let components: String
    let clearsVersions: Bool
    let incompatibleGames: [String]

    @MainActor init?(state: AppState, transition: AppState.EngineTransition) {
        guard let bottle = state.bottles.first(where: { $0.name == transition.bottleName }),
              let manifest = state.engines.first(where: { $0.id == transition.targetID })?.manifest
                ?? AppState.knownManifests.first(where: { $0.id == transition.targetID }) else { return nil }
        source = bottle
        target = manifest
        let settings = bottle.settings
        let current = state.engines.first { $0.id == settings.engineID }?.manifest
        let packages = state.rendererPackages
        let installed = state.installedRendererIDs
        let projected = EngineRendererSetup(from: settings, to: manifest, available: packages, installed: installed)
        setup = projected
        games = state.rendererGames(in: bottle)
        plan = EngineSwitchPlan(engineInstalled: state.engines.contains { $0.id == manifest.id && $0.isComplete },
                                refreshesWindows: EngineManifest.needsPrefixRefresh(from: current, to: manifest),
                                downloadsRenderers: projected.packages.contains { !installed.contains($0.id) })
        let from = state.engineMenu(currentID: settings.engineID)
        let to = state.engineMenu(currentID: manifest.id)
        targetName = to?.versionLabel ?? manifest.engineLabel.short
        var rows = VersionChanges()
        if let name = from?.currentName, name == to?.currentName,
           let previous = from?.current?.revisionLabel, let next = to?.current?.revisionLabel,
           previous != next {
            rows.rows.append(.init(name: name, from: previous, to: next))
        } else {
            rows.rows.append(.init(name: L("Engine"), from: from?.assignmentLabel ?? settings.engineID, to: targetName))
        }
        let compatible = manifest.compatibleRenderers(in: packages)
        let modes = Set(packages.map(\.mode)).sorted { $0.rawValue < $1.rawValue }
        for mode in modes {
            let newer = compatible.contains { $0.mode == mode && $0.isStandard && $0.id != settings.defaultPackage(for: mode) }
            rows.addRenderer(mode, name: manifest.rendererTypeName(mode), from: settings, to: projected.after,
                             games: games, packages: packages, includeHeld: newer)
        }
        if rows.rows.count == 1, manifest.family == .wine, current?.family == .wine {
            rows.notes.append(L("Renderer versions are unchanged."))
        }
        changes = rows
        clearsVersions = projected.after.rendererPackages != settings.rendererPackages
        incompatibleGames = games.compactMap { game in
            guard let mode = game.mode, let id = game.graphics(in: projected.after).versions[mode.rawValue]?.packageID,
                  !compatible.contains(where: { $0.mode == mode && $0.id == id }) else { return nil }
            return game.name
        }
        let changed = current.map { EngineSwitchPlan.changedComponents(from: $0, to: manifest) } ?? []
        components = VersionChanges.list(changed.map { key -> String in
            switch key {
            case "wine": return "Wine"
            case "runtime": return L("Support libraries")
            case "winetricks": return "Winetricks"
            case "vulkan": return "Vulkan"
            default: return Renderer(rawValue: key).map(manifest.rendererTypeName) ?? key
            }
        })
    }

    @MainActor func isCurrent(_ state: AppState) -> Bool {
        guard let bottle = state.bottles.first(where: { $0.name == source.name }),
              bottle.settings.hasSameEngineSelection(as: source.settings),
              state.rendererGames(in: bottle) == games else { return false }
        let live = EngineRendererSetup(from: bottle.settings, to: target, available: state.rendererPackages,
                                       installed: state.installedRendererIDs)
        return live.matches(setup)
    }
}
