import Foundation

/// Windows clients share the IDs and executable paths in the launcher recipes.
/// A connected store account by itself does not install a client in Wine.
public enum GameLauncher: String, CaseIterable, Identifiable, Sendable {
    case steam
    case battleNet = "battle-net"
    case epic = "epic-games"
    case galaxy = "gog-galaxy"
    case ea = "ea-app"
    case ubisoft = "ubisoft-connect"
    case rockstar

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .steam: "Steam"
        case .battleNet: "Battle.net"
        case .epic: "Epic Games"
        case .galaxy: "GOG Galaxy"
        case .ea: "EA app"
        case .ubisoft: "Ubisoft Connect"
        case .rockstar: "Rockstar"
        }
    }

    public init?(source: LibrarySource) {
        switch source {
        case .steam: self = .steam
        case .battlenet: self = .battleNet
        case .epic: self = .epic
        case .gog: self = .galaxy
        case .pin: return nil
        }
    }

    /// Imported environments may have the client but no recorded recipe.
    /// Prefer the saved arguments and never infer a client from a title prefix.
    public func installedPin(in bottle: Bottle) -> Pin? {
        guard let recipe = try? BundledData.shared.recipes[id],
              let standard = recipe.steps.compactMap({ step -> Pin? in
                  if case .pin(let pin) = step { return pin }
                  return nil
              }).first else { return nil }
        let filename = URL(fileURLWithPath: standard.path).lastPathComponent
        let saved = bottle.settings.pins.filter { pin in
            pin.path.caseInsensitiveCompare(standard.path) == .orderedSame ||
                (pin.name == standard.name &&
                 (pin.path as NSString).lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame)
        }
        return (saved + [standard]).first {
            PEExportName.isWindowsExecutable(at: $0.executableURL(driveC: bottle.driveC))
        }
    }
}

/// An explicit destination that disappeared must never fall back to another one.
public enum EnvironmentDestination {
    public static func resolved(_ names: [String], explicit: String? = nil) -> String? {
        if let explicit { return names.contains(explicit) ? explicit : nil }
        return names.count == 1 ? names.first : nil
    }
}
