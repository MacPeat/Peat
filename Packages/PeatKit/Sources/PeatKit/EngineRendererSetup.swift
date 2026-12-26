import Foundation

/// The review, installer and switch use the same compatible set. Project the
/// result before downloading so a game-only choice isn't lost behind a generic
/// list of the target engine's components.
public struct EngineRendererSetup: Sendable {
    public let packages: [RendererPackage]
    public let after: BottleSettings
    private let source: BottleSettings
    private let targetID: String

    public func matches(_ other: Self) -> Bool {
        targetID == other.targetID && source.hasSameEngineSelection(as: other.source)
            && after.hasSameEngineSelection(as: other.after) && packages.map(\.id) == other.packages.map(\.id)
    }

    public init(from settings: BottleSettings, to target: EngineManifest,
                available: [RendererPackage], installed: Set<String>) {
        source = settings
        targetID = target.id
        let compatible = target.compatibleRenderers(in: available)
        let supported = Dictionary(compatible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let custom = Set(available.filter(\.isCustom).map(\.id))
        let rollback = settings.engineID != target.id && EngineManifest.isAtOrAfter(current: settings.engineID, wanted: target.id)
        let preserve = rollback || settings.engineVersionPinned
        var result = settings
        result.rendererPackages = settings.rendererPackages.filter { key, id in supported[id]?.mode.rawValue == key }

        // A rollback should not incidentally upgrade compatible renderers. An
        // imported build is always an explicit choice, never a catalog upgrade.
        let retained = (settings.resolvedRendererPackages ?? [:]).filter { key, id in
            guard let package = supported[id], package.mode.rawValue == key, installed.contains(id) else { return false }
            return preserve || package.isCustom
        }
        let choices = result.rendererPackages.merging(retained) { held, _ in held }
        packages = target.setupRenderers(in: available, pins: choices)
        let staged = installed.union(packages.map(\.id))
        let resolver = target.resolver(packages: compatible)
        var resolved = retained
        for mode in InstalledEngine.backendOrder where resolved[mode.rawValue] == nil {
            resolved[mode.rawValue] = resolver.select(mode, installed: staged.contains)?.id
        }
        result.resolvedRendererPackages = target.family == .wine ? resolved : nil
        for (item, game) in settings.gameGraphics {
            for (key, version) in game.versions {
                guard case let .selected(id) = version, !custom.contains(id) else { continue }
                if let package = supported[id], package.mode.rawValue == key,
                   preserve || result.rendererPackages[key] != nil || resolved[key] == nil {
                    continue
                }
                // Kept versions survive even if the user will need to pick a
                // compatible build later. A regular update can follow setup.
                result.gameGraphics[item]?.versions[key] = nil
            }
        }
        after = result
    }
}

extension InstalledEngine {
    public func rendererSetup(from settings: BottleSettings) throws -> EngineRendererSetup {
        let packages = try rendererStore.availablePackages()
        return EngineRendererSetup(from: settings, to: manifest, available: packages,
                                   installed: Set(packages.filter(rendererStore.installed).map(\.id)))
    }
}
