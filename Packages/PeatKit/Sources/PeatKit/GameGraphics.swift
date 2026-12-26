import Foundation

/// One installation can follow a recipe and still use a particular release of its
/// renderer. Changing modes and changing versions are independent operations.
public struct GameGraphics: Codable, Equatable, Sendable {
    public var mode: Renderer?
    public var versions: [String: RendererPreference.Version] = [:]

    public init(legacy: RendererPreference? = nil) {
        mode = legacy?.mode
        if let legacy { versions[legacy.mode.rawValue] = legacy.version }
    }

    /// Settings, Play and the CLI must agree when a game follows Automatic.
    /// Keep a forced request distinct from the chosen fallback for launch-time
    /// checks (for example a game that requires Direct3D 12).
    public func renderer(in settings: BottleSettings, entry: GameDBEntry?, requested: Renderer? = nil,
                         recipe: Renderer? = nil, pin: Renderer? = nil) -> (request: Renderer?, chosen: Renderer) {
        let request = settings.launchRenderer(for: entry, requested: requested, gameOverride: mode ?? recipe)
        let chosen = Renderer.choose(requested: request, gameOverride: mode, row: entry?.effectiveRenderer(),
                                     environmentExplicit: settings.rendererExplicit, pin: pin, environment: settings.renderer,
                                     nativeVulkan: entry?.nativeVulkan == true)
        return (request, chosen)
    }

    /// The environment is already the enclosing record. A program's UUID stays
    /// the same when its environment is renamed or the program moves.
    public static func key(for itemID: String) -> String {
        PinID.uuid(in: itemID).map { "pin:\($0)" } ?? itemID
    }
}

extension BottleSettings {
    /// Previous versions stored one choice per library title. Keep it as a
    /// fallback for each copy until the player changes that copy's settings.
    public func graphics(for itemID: String, legacy: RendererPreference?) -> GameGraphics {
        gameGraphics[GameGraphics.key(for: itemID)] ?? GameGraphics(legacy: legacy)
    }

    public mutating func setGraphics(_ graphics: GameGraphics, for itemID: String) {
        gameGraphics[GameGraphics.key(for: itemID)] = graphics
    }

    var gamePackageIDs: Set<String> {
        Set(gameGraphics.values.flatMap { $0.versions.values.compactMap(\.packageID) })
    }

    public func defaultPackage(for mode: Renderer) -> String? {
        rendererPackages[mode.rawValue] ?? resolvedRendererPackages?[mode.rawValue]
    }

    public func package(for mode: Renderer, game: GameGraphics) -> String? {
        if let choice = game.versions[mode.rawValue] {
            return choice.packageID ?? resolvedRendererPackages?[mode.rawValue]
        }
        return defaultPackage(for: mode)
    }

    /// Releasing a hold does not adopt a newer package. The player can review it later.
    public mutating func keepRenderer(_ keep: Bool, for mode: Renderer, current: String,
                                      legacy: [String: RendererPreference] = [:]) {
        if !keep {
            // Earlier versions let a game bypass an environment hold with
            // Recommended. Releasing it must not change that game's version.
            let key = mode.rawValue
            if let prior = resolvedRendererPackages?[key], prior != current {
                for (id, preference) in legacy where preference.mode == mode && preference.version == .recommended {
                    let item = GameGraphics.key(for: id)
                    if gameGraphics[item] == nil { gameGraphics[item] = GameGraphics(legacy: preference) }
                }
                for id in gameGraphics.keys where gameGraphics[id]?.versions[key] == .recommended {
                    gameGraphics[id]?.versions[key] = .selected(prior)
                }
            }
            if resolvedRendererPackages == nil { resolvedRendererPackages = [:] }
            resolvedRendererPackages?[mode.rawValue] = current
        }
        rendererPackages[mode.rawValue] = keep ? current : nil
    }

    public mutating func chooseGameVersion(_ packageID: String?, for mode: Renderer, itemID: String,
                                           legacy: RendererPreference?, keep: Bool? = nil) {
        var game = graphics(for: itemID, legacy: legacy)
        let key = mode.rawValue
        let kept = keep ?? (game.versions[key]?.isKept == true)
        if let packageID, kept {
            game.versions[key] = .pinned(packageID)
        } else if let packageID, packageID != defaultPackage(for: mode) {
            game.versions[key] = .selected(packageID)
        } else {
            game.versions[key] = nil
        }
        setGraphics(game, for: itemID)
    }

    /// A manual default change leaves different per-game versions alone. A
    /// reviewed update also brings those games along unless explicitly kept.
    mutating func setRendererDefault(_ id: String, for mode: Renderer, updating games: Set<String> = []) {
        let key = mode.rawValue
        if rendererPackages[key] != nil {
            rendererPackages[key] = id
        } else {
            if resolvedRendererPackages == nil { resolvedRendererPackages = [:] }
            resolvedRendererPackages?[key] = id
        }
        for item in gameGraphics.keys {
            guard case let .selected(previous) = gameGraphics[item]?.versions[key],
                  games.contains(item) || previous == id else { continue }
            gameGraphics[item]?.versions[key] = nil
        }
    }
}

extension BottleStore {
    /// Epic has one installed Windows copy. Move its choices with the files.
    /// Write the destination first so a failed second write never loses them.
    public func moveGameGraphics(_ itemID: String, from source: String, to destination: String) throws {
        guard source != destination else { return }
        var original = try get(source)
        let key = GameGraphics.key(for: itemID)
        guard let graphics = original.settings.gameGraphics.removeValue(forKey: key) else { return }
        var target = try get(destination)
        target.settings.gameGraphics[key] = graphics
        try target.save()
        try original.save()
    }
}
