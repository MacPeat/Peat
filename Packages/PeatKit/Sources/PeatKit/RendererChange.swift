import Foundation

/// A Windows installation as it appears in the review. Native Vulkan games
/// participate in engine switches but don't use a Direct3D renderer.
public struct RendererGame: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let mode: Renderer?
    public let legacy: RendererPreference?

    public init(id: String, name: String, mode: Renderer?, legacy: RendererPreference?) {
        self.id = id
        self.name = name
        self.mode = mode
        self.legacy = legacy
    }

    public func graphics(in settings: BottleSettings) -> GameGraphics {
        settings.graphics(for: id, legacy: legacy)
    }

    public func package(in settings: BottleSettings) -> String? {
        mode.flatMap { settings.package(for: $0, game: graphics(in: settings)) }
    }
}

/// A change to a single renderer. A game update doesn't change its mode or
/// turn on Keep This Version. The environment action updates its default and
/// every eligible installation, even when the default is already up to date.
public struct RendererChange: Identifiable, Sendable {
    public enum Action: Equatable, Sendable {
        case update
        case choose(String)
        case inherit
    }

    public let id = UUID()
    public let before: Bottle
    public let after: BottleSettings
    public let package: RendererPackage
    public let rendererName: String
    public let games: [RendererGame]
    public let game: RendererGame?
    public let action: Action
    public var affected: [RendererGame] {
        games.filter { $0.package(in: before.settings) != $0.package(in: after) }
    }

    public init?(in bottle: Bottle, group: RendererVersionGroup, games: [RendererGame],
                 game: RendererGame? = nil, action: Action, store: RendererStore) {
        let mode = group.id, settings = bottle.settings
        let key = mode.rawValue
        let users = game.map { [$0] } ?? games.filter { $0.mode == mode }
        let current = settings.defaultPackage(for: mode) ?? group.defaultInstalledID
        let versions = group.versions
        guard game == nil || game?.mode == mode else { return nil }

        let target: RendererPackage
        var advancing = Set<String>()
        switch action {
        case .update:
            guard !settings.engineVersionPinned, settings.rendererPackages[key] == nil,
                  let standard = versions.first(where: { $0.isStandard && !$0.isInstalledOnly }),
                  store.canOffer(standard) else { return nil }
            if game == nil, versions.contains(where: { $0.id == current && $0.isCustom }) { return nil }
            func canAdvance(_ id: String?) -> Bool {
                guard let id, id != standard.id else { return false }
                return versions.contains { $0.id == id && !$0.isCustom }
            }
            for user in users where user.graphics(in: settings).versions[key]?.isKept != true {
                if canAdvance(user.package(in: settings) ?? current) {
                    advancing.insert(GameGraphics.key(for: user.id))
                }
            }
            guard !advancing.isEmpty || (game == nil && canAdvance(current)) else { return nil }
            target = standard
        case let .choose(id):
            guard let choice = versions.first(where: { $0.id == id }) else { return nil }
            target = choice
        case .inherit:
            guard game != nil, let choice = versions.first(where: { $0.id == current }) else { return nil }
            target = choice
        }

        var result = settings
        if let game {
            result.chooseGameVersion(action == .inherit ? nil : target.id, for: mode, itemID: game.id, legacy: game.legacy)
        } else {
            result.setRendererDefault(target.id, for: mode, updating: advancing)
        }
        guard !result.hasSameEngineSelection(as: settings) else { return nil }
        self.before = bottle
        self.after = result
        self.package = target
        self.rendererName = group.name
        self.games = users
        self.game = game
        self.action = action
    }
}

extension RendererStore {
    func canOffer(_ package: RendererPackage) -> Bool {
        installed(package) || !FileManager.default.fileExists(atPath: removalMarker(package).path)
    }
}

extension BottleStore {
    /// Resolve the reviewed ID against this home's trusted inventory both
    /// before and after the download. Never install a caller-supplied manifest.
    public func applyRendererChange(_ change: RendererChange,
                                    stillCurrent: @Sendable () async -> Bool = { true },
                                    progress: DownloadProgress? = nil) async throws {
        let store = RendererStore(paths: paths)
        func checked() throws -> (Bottle, RendererChange) {
            try Task.checkCancellation()
            let bottle = try get(change.before.name)
            try bottle.requireMetalVRStopped()
            let engine = try EngineStore(paths: paths).engine(bottle.settings.engineID)
            let packages = try store.availablePackages()
            let groups = engine.manifest.rendererVersionGroups(in: packages, installed: Set(packages.filter(store.installed).map(\.id)))
            let legacy = try LibraryStore(paths: paths).checkedRendererPreferences()
            guard bottle.settings.hasSameEngineSelection(as: change.before.settings),
                  change.games.allSatisfy({ $0.graphics(in: bottle.settings) == bottle.settings.graphics(for: $0.id, legacy: legacy[$0.id]) }),
                  let group = groups.first(where: { $0.id == change.package.mode }),
                  let plan = RendererChange(in: bottle, group: group, games: change.games, game: change.game,
                                            action: change.action, store: store),
                  plan.package.id == change.package.id, plan.after.hasSameEngineSelection(as: change.after) else {
                throw PeatError.failed(L10n.translate("Settings have changed. Close this review and check the new changes."))
            }
            return (bottle, plan)
        }
        let (_, reviewed) = try checked()
        try await store.install(reviewed.package, progress: progress)
        guard await stillCurrent() else {
            throw PeatError.failed(L10n.translate("Settings have changed. Close this review and check the new changes."))
        }
        let (source, plan) = try checked()
        var latest = source
        guard store.installed(plan.package) else { throw PeatError.missing(plan.package.displayName) }
        latest.settings = plan.after
        try latest.save()
    }
}
