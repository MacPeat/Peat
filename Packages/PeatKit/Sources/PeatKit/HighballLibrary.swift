import Darwin
import Foundation

/// A read-only review of the Windows environments in one Highball home.
/// Peat only installs engines from its own catalog. A source manifest can tell us
/// the architecture of an old engine, never what to download or execute.
public struct HighballLibrary: Sendable {
    public enum Mode: String, Codable, Sendable { case copy, link }

    public struct Origin: Codable, Sendable {
        public let path: String
        public let mode: Mode
    }

    public struct Environment: Identifiable, Sendable {
        public var id: String { source.name }
        public var originalEngineID: String { source.settings.engineID }
        public let name: String
        public let engine: EngineManifest
        public let canClone: Bool
        fileprivate let source: Bottle
        fileprivate let prefix: URL
    }

    public static var defaultHome: URL {
        let home = URL.applicationSupportDirectory.appending(path: "Highball", directoryHint: .isDirectory)
        return PeatPaths.configuredHome(from: home.appending(path: "config.json")) ?? home
    }

    public let home: URL
    public let environments: [Environment]
    public let alreadyImported: [String]
    public let unavailable: [String]
    public let downloads: [EngineManifest]
    private let destination: PeatPaths

    public init(home: URL, destination: PeatPaths) throws {
        let fm = FileManager.default
        let source = PeatPaths(home: home.standardizedFileURL.resolvingSymlinksInPath())
        guard home.isFileURL, destination.unavailableConfiguredHome == nil,
              Self.disjoint(source.home, destination.home),
              Self.disjoint(source.bottles, destination.bottles),
              Self.disjoint(source.home, destination.bottles),
              Self.disjoint(source.home, EpicStore(paths: destination).configDir),
              Self.disjoint(source.home, destination.engines) else {
            throw PeatError.failed(L10n.translate("Choose a Highball folder outside Peat’s data folder."))
        }
        let entries = try BottleStore.entries(of: source.bottles)
            .filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !entries.isEmpty else { throw PeatError.failed(L10n.translate("No Windows environments found in that Highball folder.")) }

        let catalog = try BundledData.shared
        let installed = try EngineStore(paths: destination).installedEngines(repair: false).map(\.manifest)
        let existing = try BottleStore(paths: destination).list(persistUpdates: false)
        var origins = Set(existing.compactMap { $0.settings.highball?.path })
        origins.formUnion(existing.map { $0.url.resolvingSymlinksInPath().path })
        var taken = Set<String>()
        if fm.fileExists(atPath: destination.bottles.path) {
            taken = Set(try fm.contentsOfDirectory(atPath: destination.bottles.path).map { $0.lowercased() })
        }
        var target = destination.bottles
        while !fm.fileExists(atPath: target.path), target.path != "/" { target.deleteLastPathComponent() }
        var ready = [Environment](), skipped = [String](), invalid = [String](), needed = [EngineManifest]()
        for url in entries {
            let name = url.lastPathComponent
            let prefix = url.resolvingSymlinksInPath()
            guard Self.disjoint(prefix, destination.home), Self.disjoint(prefix, destination.bottles),
                  var bottle = try? Bottle.load(url), bottle.settings.highball == nil,
                  fm.fileExists(atPath: bottle.driveC.path),
                  let engine = Self.engine(for: bottle, from: source, installed: installed, catalog: catalog)
            else { invalid.append(name); continue }
            guard origins.insert(prefix.path).inserted else { skipped.append(name); continue }
            bottle.settings.name = name
            let base = BottleStore.nameProblem(name) == nil ? name : BottleStore.safeName(fromTitle: name)
            var proposed = base
            var number = 1
            while !taken.insert(proposed.lowercased()).inserted {
                let suffix = number == 1 ? " (Highball)" : " (Highball \(number))"
                proposed = String(base.prefix(64 - suffix.count)) + suffix
                number += 1
            }
            if !(installed + needed).contains(where: { $0.id == engine.id }) { needed.append(engine) }
            let canClone = HomeMove.sameLocalVolume(prefix, target)
                && (try? fm.destinationOfSymbolicLink(atPath: bottle.driveC.path)) == nil
            ready.append(Environment(name: proposed, engine: engine, canClone: canClone, source: bottle, prefix: prefix))
        }
        self.home = source.home
        self.destination = destination
        environments = ready
        alreadyImported = skipped
        unavailable = invalid
        downloads = needed
    }

    private static func disjoint(_ a: URL, _ b: URL) -> Bool {
        let left = a.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        let right = b.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        return !left.starts(with: right) && !right.starts(with: left)
    }

    private static func engine(for bottle: Bottle, from source: PeatPaths, installed: [EngineManifest],
                               catalog: BundledData) -> EngineManifest? {
        let id = bottle.settings.engineID
        guard EngineManifest.isManifestName(id) else { return nil }
        // Preserve an existing Peat install. If the original used a retired
        // archive, show the current build of the same family in import review.
        if let match = installed.first(where: { $0.id == id })
            ?? catalog.engines.first(where: { $0.id == id && !catalog.isInstalledOnly($0) }) { return match }
        let manifest = source.engine(id).appending(path: "manifest.json")
        let arch = (try? EngineManifest.load(from: manifest))?.arch
            ?? (id.hasPrefix("arm64-") ? "arm64" : id.hasPrefix("x64-") ? "x86_64" : nil)
        guard let arch else { return nil }
        let family = catalog.engineFamilies.first { $0.contains(id) }
        let profiles = family?.profiles ?? (arch == "arm64"
            ? catalog.engineFamilies.first { $0.id == "fex" }?.profiles ?? []
            : [catalog.defaultEngine.id])
        return catalog.engines.first { $0.arch == arch && profiles.contains($0.id) }
    }

    public func checkReady(mode: Mode) throws {
        guard !environments.isEmpty else { throw PeatError.missing("Highball environments") }
        guard mode != .copy || environments.allSatisfy(\.canClone) else {
            throw PeatError.failed(L10n.translate("An APFS copy needs both libraries on the same local APFS volume and a local Windows drive."))
        }
        let source = PeatPaths(home: home)
        guard RunningGames.current(paths: source)?.isEmpty != false,
              environments.allSatisfy({ ProcessTable.liveServer(forPrefix: $0.prefix) == nil }) else {
            throw PeatError.failed(L10n.translate("Quit Highball and its Windows programs before importing, then try again."))
        }
    }

    /// The caller installs the reviewed catalog downloads first. Nothing in the source is
    /// booted, migrated or written. Prepare all prefixes before publishing any of them.
    public func apply(mode: Mode) throws {
        try checkReady(mode: mode)
        let fm = FileManager.default
        let paths = destination
        let catalog = try BundledData.shared
        try paths.ensure()
        let stage = paths.bottles.appending(path: ".import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { _ = Purge.tree(at: stage) }
        var transfers = [(from: URL, to: URL)]()
        for item in environments {
            try Task.checkCancellation()
            let folder = stage.appending(path: item.name, directoryHint: .isDirectory)
            let final = paths.bottle(item.name)
            let current = try Bottle.load(item.source.directory)
            guard current.url.resolvingSymlinksInPath().path == item.prefix.path,
                  current.settings.engineID == item.originalEngineID,
                  current.settings.highball == nil,
                  Self.disjoint(item.prefix, paths.home), Self.disjoint(item.prefix, paths.bottles),
                  !fm.fileExists(atPath: final.path) else {
                throw PeatError.failed(L10n.translate("The library changed. Review the import again."))
            }
            switch mode {
            case .copy:
                // clonefile refuses cross-volume copies. Never fall back to writing a full game.
                try SteamGameCarryOver.cloneTree(item.prefix, folder)
                try Self.rebaseDrive(in: folder, source: item.prefix)
            case .link:
                try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                try fm.createSymbolicLink(atPath: Bottle.link(in: folder).path, withDestinationPath: item.prefix.path)
            }
            var settings = current.settings
            settings.name = item.name
            settings.highball = Origin(path: item.prefix.path, mode: mode)
            if settings.engineID != item.engine.id {
                settings.engineID = item.engine.id
                settings.engineVersionPinned = false
                settings.engineAppDefaultsSynced = nil
            } else if catalog.engineFamilies.contains(where: {
                $0.contains(settings.engineID) && !$0.profiles.contains(settings.engineID)
            }) {
                settings.engineVersionPinned = true
            }
            let prefix = mode == .link ? Bottle.link(in: final) : final
            for index in settings.pins.indices {
                let path = settings.pins[index].path
                if let relative = Self.relative(path, under: item.source.url) {
                    settings.pins[index].path = prefix.appending(path: relative).path
                }
            }
            try Bottle(url: folder, settings: settings).save()
            transfers.append((folder, final))
        }

        let source = PeatPaths(home: home)
        let epic = EpicStore(paths: paths)
        try EpicStore.withInstalledLock(epic.configDir) {
            var metadata = try epic.highballRecords(from: source, environments: environments, mode: mode)
            let names = Dictionary(uniqueKeysWithValues: environments.map { ($0.id, $0.name) })
            if let history = try LibraryStore(paths: paths).importedHistory(from: source, names: names) {
                metadata.append(history)
            }
            try Task.checkCancellation()
            try checkReady(mode: mode)
            var published = [URL]()
            var written = [ImportFile]()
            do {
                for transfer in transfers {
                    guard renamex_np(transfer.from.path, transfer.to.path, UInt32(RENAME_EXCL)) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    published.append(transfer.to)
                }
                for file in metadata {
                    try file.write()
                    written.append(file)
                }
            } catch {
                for file in written.reversed() { file.undo() }
                for folder in published { _ = Purge.tree(at: folder) }
                throw error
            }
        }
    }

    // Some Wine builds use an absolute C: mapping. Repoint that mapping inside
    // the clone only. Mac user folders and external drives stay external.
    private static func rebaseDrive(in folder: URL, source: URL) throws {
        let fm = FileManager.default
        let drives = folder.appending(path: "dosdevices")
        guard fm.fileExists(atPath: drives.path) else { return }
        guard (try? fm.destinationOfSymbolicLink(atPath: drives.path)) == nil else {
            throw PeatError.failed(L10n.translate("The environment’s drive mappings are external. Choose Live Link."))
        }
        let c = drives.appending(path: "c:")
        if let target = try? fm.destinationOfSymbolicLink(atPath: c.path), target.hasPrefix("/") {
            guard URL(fileURLWithPath: target).resolvingSymlinksInPath().path == source.appending(path: "drive_c").path else {
                throw PeatError.failed(L10n.translate("The environment’s drive mappings are external. Choose Live Link."))
            }
            try fm.removeItem(at: c)
            try fm.createSymbolicLink(atPath: c.path, withDestinationPath: "../drive_c")
        }
    }

    static func relative(_ path: String, under root: URL) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let prefix = root.standardizedFileURL.path + "/"
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard normalized.hasPrefix(prefix) else { return nil }
        return String(normalized.dropFirst(prefix.count))
    }
}

extension EpicStore {
    /// Keep a local Windows install visible while Peat's own store is signed out.
    /// The installer account and its refresh tokens don't belong to the prefix.
    public func highballInstalls(in bottles: [Bottle]) -> [(game: Game, record: InstalledGame)] {
        let imported = bottles.filter { $0.settings.highball != nil }
        guard !imported.isEmpty, let records = try? Self.readInstalled(configDir) else { return [] }
        return records.compactMap { app, value in
            guard let entry = value as? [String: Any], let path = entry["install_path"] as? String,
                  imported.contains(where: { Self.isInstalled(path: path, inDriveC: $0.driveC) }),
                  FileManager.default.fileExists(atPath: path),
                  let data = try? JSONSerialization.data(withJSONObject: entry),
                  let record = try? JSONDecoder().decode(InstalledGame.self, from: data),
                  !record.isMac, record.app_name == app else { return nil }
            return (Game(app_name: app, app_title: entry["title"] as? String ?? app), record)
        }.sorted { $0.game.app_title < $1.game.app_title }
    }

    /// Legendary indexes Windows installs outside their environment. Rebase only
    /// records owned by a reviewed drive, preserving every existing Peat install.
    fileprivate func highballRecords(from source: PeatPaths, environments: [HighballLibrary.Environment],
                                     mode: HighballLibrary.Mode) throws -> [ImportFile] {
        let old = EpicStore(paths: source).configDir
        guard let incoming = try Self.readInstalledIfThere(old) else { return [] }
        let fm = FileManager.default
        let file = configDir.appending(path: "installed.json")
        let previous = fm.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
        var records = try Self.readInstalledIfThere(configDir) ?? [:]
        var updates = [ImportFile]()
        let originalCount = records.count
        for (app, value) in incoming where records[app] == nil {
            guard var entry = value as? [String: Any], (entry["platform"] as? String ?? "Windows") == "Windows",
                  let path = entry["install_path"] as? String, fm.fileExists(atPath: path),
                  let item = environments.first(where: { Self.isInstalled(path: path, inDriveC: $0.source.driveC) }),
                  let relative = HighballLibrary.relative(path, under: item.source.driveC) else { continue }
            let target = paths.bottle(item.name)
            let prefix = mode == .link ? Bottle.link(in: target) : target
            entry["install_path"] = prefix.appending(path: "drive_c").appending(path: relative).path
            if let save = entry["save_path"] as? String,
               let suffix = HighballLibrary.relative(save, under: item.source.url) {
                entry["save_path"] = prefix.appending(path: suffix).path
            }
            records[app] = entry
            for name in Self.manifestNames(app, entry: entry) where !name.contains("\0") {
                let from = old.appending(path: "manifests/\(name)")
                let to = configDir.appending(path: "manifests/\(name)")
                guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { continue }
                updates.append(ImportFile(url: to, previous: nil, data: try Data(contentsOf: from)))
            }
        }
        if records.count > originalCount {
            let data = try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
            updates.append(ImportFile(url: file, previous: previous, data: data))
        }
        return updates
    }
}

/// A small metadata update staged in memory. Refuse concurrent edits and preserve
/// prior contents if a later record fails to publish.
struct ImportFile {
    let url: URL
    let previous: Data?
    let data: Data

    func write() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let previous {
            guard try Data(contentsOf: url) == previous else {
                throw PeatError.failed(L10n.translate("The library changed. Review the import again."))
            }
            try data.write(to: url, options: .atomic)
        } else {
            try data.write(to: url, options: .withoutOverwriting)
        }
    }

    func undo() {
        guard (try? Data(contentsOf: url)) == data else { return }
        if let previous { try? previous.write(to: url, options: .atomic) }
        else { try? FileManager.default.removeItem(at: url) }
    }
}
