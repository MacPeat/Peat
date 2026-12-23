import Foundation
import Darwin
import Synchronization

/// The bridge and passive publisher share a lock so a passive update cannot overwrite
/// a game's own Rich Presence. Socket I/O runs on utility threads, never the main actor.
public final class DiscordPresence: Sendable {
    public static let shared = DiscordPresence()
    public static let enabledDefaultsKey = "discordSharingEnabled"
    private let loadCatalog: @Sendable (PeatPaths) async -> DiscordGameCatalog?
    private let socketPaths: @Sendable () -> [String]
    private struct Permission {
        var enabled = false
        var generation: UInt64 = 0
    }

    private struct Helpers {
        var bridge: DiscordBridge?
        var processes: [String: Process] = [:]
    }

    private struct Activity {
        var richClients: Set<UUID> = []
        var passive: DiscordSocket?
        var passiveIdentity: String?
        var message = "Waiting for a game"

        mutating func clearPassive() {
            if let passive {
                if let clear = try? DiscordIPC.Frame(opcode: 1, json: ["cmd": "SET_ACTIVITY", "nonce": UUID().uuidString,
                                                                       "args": ["pid": Int(getpid()), "activity": NSNull()]]) {
                    try? passive.write(clear)
                }
                passive.stop()
            }
            passive = nil; passiveIdentity = nil
        }
    }

    // Revocation must stay independent of helper startup and socket I/O. Only
    // helpers and activity may take the permission lock, never the reverse.
    private let permission = Mutex(Permission())
    private let helpers = Mutex(Helpers())
    private let activity = Mutex(Activity())

    public var status: String { isEnabled ? activity.withLock { $0.message } : "Discord sharing is off" }
    /// Whether a Discord client serves its local socket: Discord's own app, or another client that
    /// speaks its IPC, such as Vesktop with its Rich Presence (arRPC) setting on. The bridge needs
    /// nothing more, and a player on Vesktop got no game activity while Peat looked for
    /// Discord's app by its bundle id alone (Discord, 2026-10-08).
    public var clientSocketPresent: Bool { socketPaths().contains { FileManager.default.fileExists(atPath: $0) } }
    public var isEnabled: Bool { permission.withLock { $0.enabled } }
    public init() {
        let store = DiscordCatalogStore()
        loadCatalog = { await store.load(paths: $0) }
        socketPaths = { DiscordIPC.socketPaths() }
    }
    init(socketPaths: @escaping @Sendable () -> [String],
         loadCatalog: (@Sendable (PeatPaths) async -> DiscordGameCatalog?)? = nil) {
        self.socketPaths = socketPaths
        let store = DiscordCatalogStore()
        self.loadCatalog = loadCatalog ?? { await store.load(paths: $0) }
    }

    /// Revoke permission immediately, including updates waiting for a catalog response.
    /// The session worker cancels and stops its connections/helpers off the main actor.
    public func setEnabled(_ value: Bool) {
        permission.withLock { permission in
            if permission.enabled != value { permission.generation &+= 1 }
            permission.enabled = value
        }
    }

    private func mayShare(generation expected: UInt64? = nil) -> Bool {
        !Task.isCancelled && permission.withLock { $0.enabled && (expected == nil || $0.generation == expected) }
    }

    /// Called with the *effective* Wine environment, after server sync adoption. The helper
    /// must not cold-start a wineserver with different sync flags from the game it serves.
    public func ensureBridge(engine: InstalledEngine, bottle: Bottle, environment: [String: String], helperURL: URL? = nil) {
        guard mayShare(), socketPaths().contains(where: { FileManager.default.fileExists(atPath: $0) }) else { return }
        guard !bottle.needsImportSetup, (try? bottle.checkLinkAccess()) != nil else { return }
        guard FileManager.default.fileExists(atPath: bottle.driveC.appending(path: "windows").path) else { return }
        guard let helper = helperURL ?? Bundle.main.url(forResource: "highball-discord-bridge", withExtension: "exe"),
              FileManager.default.fileExists(atPath: helper.path) else { return }
        var waiting: (Process, DiscordBridge, String)?
        helpers.withLock { state in
            guard mayShare() else { return }
            let prefix = bottle.url.resolvingSymlinksInPath().path
            if let process = state.processes[prefix], process.isRunning { return }
            do {
                if state.bridge == nil {
                    state.bridge = try DiscordBridge(socketPaths: socketPaths) { [weak self] id, active in
                        self?.richActivity(id, active: active)
                    }
                }
                guard let bridge = state.bridge else { return }
                let process = Process()
                process.executableURL = engine.wineBinary
                process.arguments = [helper.path]
                process.environment = environment.merging([
                    "HIGHBALL_DISCORD_PORT": String(bridge.port), "HIGHBALL_DISCORD_TOKEN": bridge.token,
                    "HIGHBALL_DISCORD_PREFIX": prefix,
                ]) { $1 }
                // Windows plumbing directory: SessionWatch and the idle-prefix rule must not
                // mistake the helper for a game or prevent a renderer/engine restart.
                process.currentDirectoryURL = bottle.driveC.appending(path: "windows")
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard mayShare() else { return }
                try process.run()
                state.processes[prefix] = process
                waiting = (process, bridge, prefix)
            } catch { /* Presence must never keep a game from launching. */ }
        }
        // This runs on the session worker after launch. Shutdown does not wait on readiness.
        if let (process, bridge, prefix) = waiting {
            let deadline = Date().addingTimeInterval(3)
            while mayShare() && process.isRunning && !bridge.isReady(prefix: prefix) && Date() < deadline { usleep(20_000) }
        }
    }

    public func retainBridges(for prefixes: [URL]) {
        let active = Set(prefixes.map { $0.resolvingSymlinksInPath().path })
        helpers.withLock { state in
            for prefix in Array(state.processes.keys) where !active.contains(prefix) {
                state.bridge?.stopControl(prefix: prefix)
                // A failed/slow helper may not have established its control connection yet.
                if let process = state.processes[prefix], process.isRunning, state.bridge?.isReady(prefix: prefix) != true {
                    process.terminate()
                }
                state.processes[prefix] = nil
            }
        }
    }

    func richActivity(_ id: UUID, active: Bool) {
        activity.withLock { state in
            if active && mayShare() {
                state.richClients.insert(id)
                state.clearPassive() // Clear BEFORE forwarding the richer activity to Discord.
                state.message = "Game Rich Presence connected"
            } else { state.richClients.remove(id) }
        }
    }

    public func update(games: [DiscordRunningGame], paths: PeatPaths = PeatPaths()) async {
        guard mayShare() else { return }
        let revision = permission.withLock { $0.generation }
        guard !games.isEmpty else {
            activity.withLock { state in
                state.clearPassive()
                state.message = state.richClients.isEmpty ? "Waiting for a game" : "Game Rich Presence connected"
            }
            return
        }
        // Avoid the public catalog request unless a local Discord client is available.
        guard socketPaths().contains(where: { FileManager.default.fileExists(atPath: $0) }) else {
            activity.withLock { state in
                state.clearPassive()
                state.message = "Open Discord to share your game"
            }
            return
        }
        if activity.withLock({ !$0.richClients.isEmpty }) { return }
        let catalog = await loadCatalog(paths)
        guard mayShare(generation: revision) else { return }
        publish(games: games, catalog: catalog, generation: revision)
    }

    func publish(games: [DiscordRunningGame], catalog: DiscordGameCatalog?, generation: UInt64? = nil) {
        activity.withLock { state in
            guard mayShare(generation: generation) else { return }
            guard state.richClients.isEmpty else { state.clearPassive(); state.message = "Game Rich Presence connected"; return }
            guard !games.isEmpty else { state.clearPassive(); state.message = "Waiting for a game"; return }
            guard let catalog else { state.clearPassive(); state.message = "Discord's game catalog is unavailable"; return }
            // Keep a live selected game stable; otherwise the most recently started game wins.
            let ordered = games.sorted {
                if $0.identity == $1.identity { return false }
                if $0.identity == state.passiveIdentity { return true }
                if $1.identity == state.passiveIdentity { return false }
                return $0.started > $1.started
            }
            guard let (game, app) = ordered.compactMap({ game in
                catalog.match(steamID: game.steamID, title: game.title, executable: game.executable).map { (game, $0) }
            }).first else { state.clearPassive(); state.message = "This game is not in Discord's catalog"; return }
            do {
                if state.passiveIdentity == game.identity, let passive = state.passive {
                    // A closed Discord socket must reconnect even if the game did not change.
                    var p = pollfd(fd: passive.fd, events: Int16(POLLIN), revents: 0)
                    if poll(&p, 1, 0) == 0 { return }
                    let frame = try passive.readFrame(timeout: 0.5)
                    if frame.opcode == 3 {
                        try passive.write(DiscordIPC.Frame(opcode: 4, payload: frame.payload))
                        return
                    }
                    if frame.opcode == 1 { return }
                    state.clearPassive()
                } else { state.clearPassive() }
                let socket = try DiscordIPC.connect(paths: socketPaths())
                do {
                    try socket.write(DiscordIPC.Frame(opcode: 0, json: ["v": 1, "client_id": app.id]))
                    try waitFor(socket, event: "READY", nonce: nil)
                    guard mayShare(generation: generation) else { throw CancellationError() }
                    let nonce = UUID().uuidString
                    try socket.write(DiscordIPC.Frame(opcode: 1, json: [
                        "cmd": "SET_ACTIVITY", "nonce": nonce,
                        "args": ["pid": Int(getpid()), "activity": ["timestamps": ["start": Int(game.started.timeIntervalSince1970)]]],
                    ]))
                    try waitFor(socket, event: nil, nonce: nonce)
                    guard mayShare(generation: generation) else { throw CancellationError() }
                    state.passive = socket
                    state.passiveIdentity = game.identity
                    state.message = "Sharing \(app.name)"
                } catch { socket.stop(); throw error }
            } catch { state.clearPassive(); state.message = "Discord could not accept this game's activity" }
        }
    }

    private func waitFor(_ socket: DiscordSocket, event: String?, nonce: String?) throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            guard mayShare() else { throw CancellationError() }
            let frame = try socket.readFrame(timeout: max(0.01, deadline.timeIntervalSinceNow))
            if frame.opcode == 3 { try socket.write(DiscordIPC.Frame(opcode: 4, payload: frame.payload)); continue }
            guard frame.opcode == 1, let json = frame.json else { throw PeatError.failed("Discord rejected IPC") }
            if json["evt"] as? String == "ERROR" { throw PeatError.failed("Discord rejected activity") }
            if let event, json["evt"] as? String == event { return }
            if let nonce, json["nonce"] as? String == nonce { return }
        }
        throw PeatError.failed("Discord IPC timed out")
    }
    public func stop() {
        helpers.withLock { state in
            state.bridge?.stop()
            state.bridge = nil
            // The control connection ends the Windows helper without killing its prefix.
            state.processes.removeAll()
        }
        activity.withLock { state in
            state.clearPassive()
            state.richClients.removeAll()
            state.message = "Discord sharing stopped"
        }
    }
}
