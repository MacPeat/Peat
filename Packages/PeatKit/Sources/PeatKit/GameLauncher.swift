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

    var recipePin: Pin? {
        guard let recipe = try? BundledData.shared.recipes[id], recipe.kind == .launcher else { return nil }
        for case let .pin(pin) in recipe.steps { return pin }
        return nil
    }

    /// Imported environments may have the client but no recorded recipe.
    /// Prefer the saved arguments and never infer a client from a title prefix.
    public func installedPin(in bottle: Bottle) -> Pin? {
        installedPin(in: bottle, insideDriveOnly: false)
    }

    /// Before the player trusts a new library, only inspect regular programs
    /// inside its Windows drive, including pins read from Highball settings.
    func installedPin(in bottle: Bottle, insideDriveOnly: Bool) -> Pin? {
        guard var standard = recipePin else { return nil }
        if self == .battleNet {
            standard.environment = standard.environment.filter { bottle.settings.environment[$0.key] == nil }
        }
        let filename = URL(fileURLWithPath: standard.path).lastPathComponent
        let saved = bottle.settings.pins.filter { pin in
            pin.path.caseInsensitiveCompare(standard.path) == .orderedSame ||
                (pin.name == standard.name &&
                 (pin.path as NSString).lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame)
        }
        let installed = (saved + [standard]).first {
            let url = $0.executableURL(driveC: bottle.driveC)
            if insideDriveOnly {
                guard ImportPrefix.isFile(url),
                      url.resolvingSymlinksInPath().path.hasPrefix(bottle.driveC.resolvingSymlinksInPath().path + "/") else { return false }
            }
            return PEExportName.isWindowsExecutable(at: url)
        }
        // A game needing attention may be the only way back to a client
        // installed somewhere else. Consult the Agent only after import.
        guard installed == nil, self == .battleNet, !insideDriveOnly,
              let client = BattleNetLibrary.client(in: bottle),
              PEExportName.isWindowsExecutable(at: client) else { return installed }
        standard.path = Pin.storagePath(for: client, driveC: bottle.driveC)
        return standard
    }
}

public enum LauncherDestination: Hashable, Sendable {
    case windows(GameLauncher, String)
    case choose(GameLauncher)
    case steamForMac
}

/// One button per installed client. Steam for Mac is a separate choice even
/// when a Windows environment is named "Mac".
public struct LauncherGroup: Identifiable, Sendable {
    public let client: GameLauncher
    public let copies: [LauncherDestination]
    public var id: GameLauncher { client }
    public var onlyCopy: LauncherDestination? { copies.count == 1 ? copies.first : nil }

    public static func installed(environments: [String], steamForMac: Bool,
                                 hasLauncher: (GameLauncher, String) -> Bool) -> [Self] {
        GameLauncher.allCases.compactMap { client in
            var copies = environments.filter { hasLauncher(client, $0) }
                .map { LauncherDestination.windows(client, $0) }
            if client == .steam && steamForMac { copies.append(.steamForMac) }
            return copies.isEmpty ? nil : Self(client: client, copies: copies)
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
