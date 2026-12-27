import Foundation

/// Which bundled engine manifests an install may see. A build still being tested
/// ships with a `channel`: "preview" shows it only where the preview key is set, "beta" also to
/// installs that get beta builds, and no channel shows it to everyone. Opening a line to players is
/// then a data change. An unknown channel stays hidden, so a typo cannot hand an engine to everyone.
public enum EngineChannels {
    public static func visibleManifests(in catalog: BundledData, defaults: UserDefaults = .standard,
                                        forRecipes: Bool = false) -> [EngineManifest] {
        let beta = defaults.bool(forKey: UpdateChannels.betaDefaultsKey)
        let preview = defaults.bool(forKey: previewDefaultsKey)
        let optedIn = Set(defaults.stringArray(forKey: optInDefaultsKey) ?? [])
        return catalog.engines.filter {
            visible($0, beta: beta, preview: preview, optedIn: optedIn)
                || (forRecipes && hasStableSuccessor($0, in: catalog.engines))
        }
    }

    public static let preview = "preview"
    public static let beta = "beta"
    /// The UserDefaults key that shows preview engines. No UI on purpose:
    /// `defaults write de.himbeles.Peat previewEngines -bool true`.
    public static let previewDefaultsKey = "previewEngines"
    /// Preview engines a player took from Play for a game whose recipe asks for one (the ask's "Use the
    /// preview engine"), by engine id: seen from then on as with the preview key, for those engines only.
    public static let optInDefaultsKey = "previewEngineOptIns"

    public static func visible(channel: String?, beta: Bool, preview: Bool) -> Bool {
        switch channel {
        case nil: return true
        case Self.beta?: return beta || preview
        default: return preview
        }
    }

    /// The same rule for one engine, counting the player's opt-ins: a preview engine they took for a game, and the
    /// later revisions of its line. A player who took r4 for Forza Horizon 6 never saw r5, which carried the sound fix
    /// the game needed: the environment's Engine picker listed r4 alone and so stayed hidden (highball#672).
    public static func visible(_ manifest: EngineManifest, beta: Bool, preview: Bool, optedIn: Set<String>) -> Bool {
        visible(channel: manifest.channel, beta: beta, preview: preview)
            || (manifest.channel == Self.preview && optedIn.contains { EngineManifest.isAtOrAfter(current: manifest.id, wanted: $0) })
    }

    /// Keep a recipe's verified revision available for comparison when a standard build
    /// can provide it. engineToOffer selects the newer build. The historical preview
    /// stays out of the picker and playing the game grants no preview opt-in.
    private static func hasStableSuccessor(_ pin: EngineManifest, in bundled: [EngineManifest]) -> Bool {
        guard pin.channel == preview else { return false }
        return bundled.contains {
            $0.channel == nil && $0.arch == pin.arch && EngineManifest.satisfies(current: $0, wanted: pin)
                && $0.runs(onMacOS: EngineManifest.currentMacOS)
        }
    }

    /// Whether a recipe's engine pin names a bundled engine this install may not see. Such a recipe
    /// is not offered at all: without this, Play would find the pin missing from the visible engines
    /// and tell the player to update Peat, though no update would show it either. A pin no
    /// bundled manifest carries is not hidden; that case keeps its own "update Peat" answer.
    public static func hidesPin(_ pin: String?, bundled: [EngineManifest], beta: Bool, preview: Bool,
                                optedIn: Set<String> = []) -> Bool {
        guard let pin, let manifest = bundled.first(where: { $0.id == pin }) else { return false }
        return !visible(manifest, beta: beta, preview: preview, optedIn: optedIn)
            && !hasStableSuccessor(manifest, in: bundled)
    }

    /// The preview engine a recipe pins while this install does not see it: Play offers it instead of
    /// launching the game as if the recipe did not exist, which for Microsoft Flight Simulator 2024 meant
    /// a Rosetta engine the game cannot start on (2026-10-18). nil for a visible pin, a pin on another
    /// hidden channel (beta lines reach players through beta builds) or a pin no bundled manifest carries.
    public static func previewToOffer(pin: String?, bundled: [EngineManifest], beta: Bool, preview: Bool,
                                      optedIn: Set<String>) -> EngineManifest? {
        guard let pin, let manifest = bundled.first(where: { $0.id == pin }), manifest.channel == Self.preview,
              hidesPin(pin, bundled: bundled, beta: beta, preview: preview, optedIn: optedIn) else { return nil }
        return manifest
    }

    /// Whether an environment on `current` already runs the preview line `offer` belongs to: an earlier revision the
    /// player took for the game. Play then counts the later revision as theirs too and offers the move
    /// (Recipe.previewRevisionToOffer) instead of asking whether to use a preview engine they already use. The line
    /// decides, with the bundled offer's channel saying it is in preview, whatever the installed copy of the current
    /// engine's manifest carries.
    public static func runsLine(current: EngineManifest, of offer: EngineManifest) -> Bool {
        guard offer.channel == Self.preview, let line = EngineManifest.line(of: current.id) else { return false }
        return line == EngineManifest.line(of: offer.id)
    }
}
