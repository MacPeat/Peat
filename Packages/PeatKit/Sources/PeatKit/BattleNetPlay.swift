import Foundation

/// One pending Play in one environment. The client can clear "playable" after opening,
/// then restore it before the update is complete. A shortcut also exits long before the
/// client finishes signing in. Neither event is a reason to send another Play.
public struct BattleNetPlay: Sendable {
    public enum Action: Equatable, Sendable {
        case openClient, waitForClient, waitForUpdate, sendPlay, waitForGame, cancelled
    }

    enum Status: Equatable { case closed, starting, updating, ready, launching }
    private var opened = false
    private var sawClient = false
    private var waitingForScan = false
    private var readySince: Date?
    private var finished: Action?
    /// A large download can outlast the launch timeout. Only a fresh write by
    /// the Agent while updating counts as progress, not the mere presence of a client.
    public private(set) var updateWrite: Date?

    public init() {}

    /// Call off the main thread while waiting for the hand-off. A client in a different
    /// environment cannot receive this command, even when it has the same install path.
    @concurrent public mutating func next(for game: BattleNetGame, in bottle: Bottle, engine: InstalledEngine,
                                         renderer: Renderer?, extra: [String: String]) async throws -> Action {
        if let finished { return finished }
        let clients = ProcessTable.matchingProcesses(in: [bottle.url]) { path in
            path?.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last?.lowercased() == "battle.net.exe"
        }[bottle.url] ?? []
        // IPC forwards a command, never the game recipe. Reusing an old client can
        // launch Diablo IV without its thread-priority fix and stall other Mac apps.
        if !sawClient, !opened {
            // The Agent can outlive the client and receive its Execute request.
            let agents = ProcessTable.matchingProcesses(in: [bottle.url], including: Self.isAgent)[bottle.url] ?? []
            if !clients.isEmpty || !agents.isEmpty {
                let wanted = try bottle.environment(engine: engine, renderer: renderer,
                                                    extra: BattleNetLibrary.launchEnvironment(in: bottle, extra: extra))
                if (clients + agents).contains(where: { Self.needsRestart(live: $0.environment, wanted: wanted, settings: bottle.settings) }) {
                    throw PeatError.failed(L10n.translate("Quit Battle.net and wait for its Agent to close, then press Play in Peat again. The game settings have changed."))
                }
            }
        }
        let now = Date()
        guard let start = clients.compactMap({ ProcessTable.startTime($0.pid) }).min() else {
            return advance(.closed, now: now)
        }
        let since = Date(timeIntervalSince1970: Double(start) / 1_000_000)
        let status = Self.status(for: game, in: bottle, since: since, now: now)
        if status == .updating {
            let db = BattleNetLibrary.agentDirectory(of: bottle).appending(path: "product.db")
            if let date = try? db.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date >= since, date <= now { updateWrite = date }
        }
        return advance(status, now: now)
    }

    static func isAgent(_ path: String?) -> Bool {
        guard let path, path.lowercased().hasSuffix("agent.exe") else { return false }
        let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        return normalized.contains("/battle.net/agent/") && normalized.hasSuffix("/agent.exe")
    }

    static func needsRestart(live: [String: String], wanted: [String: String], settings: BottleSettings) -> Bool {
        // A client from Windows logon or a previous renderer can have the
        // same game variables but lack the DLLs or Battle.net's Wine flags.
        if live["WINEDLLPATH_PREPEND"] != wanted["WINEDLLPATH_PREPEND"]
            || live["GRAPHICS_BACKEND"] != wanted["GRAPHICS_BACKEND"] { return true }
        if let defaults = GameLauncher.battleNet.recipePin?.environment,
           defaults.keys.contains(where: { live[$0] != wanted[$0] }) { return true }
        // Include variables from the previous game so they cannot leak to the next one.
        return settings.gameEnvironment.values.contains { game in
            game.keys.contains { live[$0] != wanted[$0] }
        }
    }

    mutating func advance(_ status: Status, now: Date) -> Action {
        if let finished { return finished }
        if status != .ready { readySince = nil }
        if status != .closed { sawClient = true }
        switch status {
        case .closed:
            if sawClient { finished = .cancelled; return .cancelled }
            if opened { return .waitForClient }
            opened = true
            waitingForScan = true
            return .openClient
        case .starting: waitingForScan = true; return .waitForClient
        case .updating: waitingForScan = false; return .waitForUpdate
        case .launching:
            // The player pressed Play in the client while we were waiting.
            finished = .waitForGame
            return .waitForGame
        case .ready:
            // A cold client can start an update four seconds after initialization.
            // Once it has updated, or for an already ready client, a second poll
            // suffices. A clean shortcut exit can cause two polls in one tick.
            if readySince == nil { readySince = now }
            guard let readySince, now.timeIntervalSince(readySince) >= (waitingForScan ? 5 : 1) else { return .waitForClient }
            finished = .waitForGame
            return .sendPlay
        }
    }

    static func status(for game: BattleNetGame, in bottle: Bottle, since: Date, now: Date) -> Status {
        let db = BattleNetLibrary.agentDirectory(of: bottle).appending(path: "product.db")
        guard let data = try? Data(contentsOf: db), let installs = try? ProductDB.installs(in: data),
              let install = installs.first(where: { $0.productCode == game.productCode && $0.uid == game.uid }),
              install.installed, install.installPath == game.installPath, install.playable,
              install.updateComplete != false else { return .updating }

        // The Agent's cached install flags can be true even at the sign-in screen.
        // Only the active client's IPC server knows when its game controller is ready.
        guard let log = clientLog(in: bottle, since: since) else {
            // Some installations disable logging. Still require a running client, time
            // to initialize, and a stable, complete install before forwarding anything.
            return now.timeIntervalSince(since) >= 30 ? .ready : .starting
        }
        func active(_ began: String, until ended: String...) -> Bool {
            guard let start = log.range(of: Data(began.utf8), options: .backwards) else { return false }
            return !ended.contains { log.range(of: Data($0.utf8), in: start.upperBound..<log.endIndex) != nil }
        }
        guard active("GameController initialization complete", until: "Game provider is no longer initialized") else {
            return .starting
        }
        // Match the complete UID. A PTR or beta can share the retail UID's prefix.
        for end in ["\r", "\n"] {
            if active("Update started: \(game.uid)\(end)", until: "Update completed: \(game.uid)\r",
                      "Update completed: \(game.uid)\n") { return .updating }
        }
        if active("LaunchBinary: uid=\(game.uid) ", until: "Game launch sequence canceled",
                  "InstallState (\(game.uid)): gameRunning=0 isGameProcessRunning=0 GameLaunching=0") {
            return .launching
        }
        return .ready
    }

    /// Battle.net also writes a short log for each forwarding process. Ignore those and
    /// any logs carried over from a previous launch or an imported environment. Inspect
    /// bounded local data only, never copy client log lines into Peat's diagnostics.
    private static func clientLog(in bottle: Bottle, since: Date) -> Data? {
        let root = bottle.driveC.resolvingSymlinksInPath().path + "/"
        let folders = Set(UserFolders.userDirectories(driveC: bottle.driveC).map {
            $0.appending(path: "AppData/Local/Battle.net/Logs").resolvingSymlinksInPath()
        })
        let keys: Set<URLResourceKey> = [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        for folder in folders where folder.path.hasPrefix(root) {
            guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { continue }
            for url in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                guard url.lastPathComponent.hasPrefix("battle.net-"), url.pathExtension == "log",
                      let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                      values.isSymbolicLink != true, let created = values.creationDate, created >= since,
                      let file = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? file.close() }
                guard var data = try? file.read(upToCount: 4096),
                      data.range(of: Data("IPC ShMem mode=server".utf8)) != nil else { continue }
                // Keep initialization at the start and the most recent update/launch
                // state at the end even if the client has been running for hours.
                let limit = 512 * 1024
                if let rest = try? file.read(upToCount: limit) { data.append(rest) }
                if let size = try? file.seekToEnd(), size > data.count {
                    var offset = UInt64(data.count)
                    if size > offset + UInt64(limit) {
                        offset = size - UInt64(limit)
                        data.append(0x0A)
                    }
                    try? file.seek(toOffset: offset)
                    if let tail = try? file.read(upToCount: limit) { data.append(tail) }
                }
                return data
            }
        }
        return nil
    }
}
