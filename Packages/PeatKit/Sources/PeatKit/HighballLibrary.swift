import Foundation

/// Existing Highball clients keep their read-only review and apply API.
public typealias HighballLibrary = LibraryImport

extension LibraryImport {
    /// The Highball home, including Highball's own override when present.
    public static var defaultHome: URL {
        let home = URL.applicationSupportDirectory.appending(path: "Highball", directoryHint: .isDirectory)
        return PeatPaths.configuredHome(from: home.appending(path: "config.json")) ?? home
    }

    public init(home: URL, destination: PeatPaths) throws {
        try self.init(source: .highball, home: home, destination: destination)
    }

    static func highballEngine(for bottle: Bottle, from source: PeatPaths, installed: [EngineManifest],
                               catalog: BundledData) -> (target: EngineManifest, needsSetup: Bool)? {
        let id = bottle.settings.engineID
        guard EngineManifest.isManifestName(id) else { return nil }
        // Only use the source manifest to identify Wine and the architecture.
        // Never install components, commands or download URLs from it.
        let file = source.engine(id).appending(path: "manifest.json")
        let recorded = ImportPrefix.isFile(file) ? try? EngineManifest.load(from: file) : nil
        let known = catalog.engines.first { $0.id == id }
        let previous = recorded?.id == id ? recorded : known
        func usable(_ manifest: EngineManifest) -> Bool {
            manifest.runs(onMacOS: EngineManifest.currentMacOS)
                && (previous == nil || manifest.arch == previous?.arch)
        }
        let available = catalog.engines.filter { usable($0) && !catalog.isInstalledOnly($0) }
        let match = installed.first { $0.id == id && usable($0) } ?? available.first { $0.id == id }
        let target: EngineManifest
        if let match {
            target = match
        } else {
            // A retired archive can move to a current build of its family.
            let arch = previous?.arch ?? (id.hasPrefix("arm64-") ? "arm64" : id.hasPrefix("x64-") ? "x86_64" : nil)
            guard let arch else { return nil }
            let family = catalog.engineFamilies.first { $0.contains(id) }
            let profiles = family?.profiles ?? (arch == "arm64"
                ? catalog.engineFamilies.first { $0.id == "fex" }?.profiles ?? []
                : [catalog.defaultEngine.id])
            guard let replacement = available.first(where: { $0.arch == arch && profiles.contains($0.id) }) else { return nil }
            target = replacement
        }
        return (target, EngineManifest.needsPrefixRefresh(from: previous, to: target))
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
    func highballRecords(from source: PeatPaths, environments: [HighballLibrary.Environment],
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
