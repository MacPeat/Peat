import Darwin
import Foundation

/// A snapshot of one source. Reading the review never boots Wine, updates the
/// original settings, connects a store account or installs an engine.
public struct LibraryImport: Sendable {
    public enum Source: String, Sendable, CaseIterable {
        case crossOver = "CrossOver"
        case highball = "Highball"

        public var defaultFolder: URL {
            switch self {
            case .crossOver: CrossOverLibrary.defaultHome
            case .highball: HighballLibrary.defaultHome
            }
        }
    }

    public enum Mode: String, Codable, Sendable { case copy, link }
    public enum CopyMethod: Equatable, Sendable {
        case clone
        case full(bytes: Int64)
    }

    public enum ReviewRequired: LocalizedError, Sendable {
        case cloneUnavailable, sizeChanged

        public var errorDescription: String? {
            switch self {
            case .cloneUnavailable: L10n.translate("Peat couldn’t create an APFS copy. Review the space needed for a full copy.")
            case .sizeChanged: L10n.translate("The copy size changed. Review the new estimate before continuing.")
            }
        }
    }

    public struct Origin: Codable, Sendable, Equatable {
        public let path: String
        public let mode: Mode
        // Existing Highball links have only path and mode.
        let identity: ImportPrefix.Identity?

        init(path: String, mode: Mode, identity: ImportPrefix.Identity? = nil) {
            self.path = path
            self.mode = mode
            self.identity = identity
        }
    }

    public struct Environment: Identifiable, Sendable {
        public var id: String { source.name }
        public var originalEngineID: String { source.settings.engineID }
        public var windows: WindowsVersion { source.settings.windowsVersion }
        public let name: String
        public let engine: EngineManifest
        public let copyMethod: CopyMethod?
        public var canClone: Bool { copyMethod == .clone }
        public let launchers: [String]
        public let sharedFolders: [String]
        fileprivate let graphics: [RendererPackage]
        let source: Bottle
        fileprivate let prefix: URL
        fileprivate let identity: ImportPrefix.Identity
        fileprivate let needsSetup: Bool
        fileprivate let highballData: Data?
    }

    /// The two confirmations have different meanings. Neither survives a
    /// change in the set of environments, import mode or reviewed location.
    public struct Selection: Sendable {
        private let reviewID: UUID?
        public var ids: Set<String> { didSet { if ids != oldValue { resetConsent() } } }
        public var mode: Mode = .copy { didSet { if mode != oldValue { resetConsent() } } }
        public var trusted = false
        public var acknowledgedLink = false

        public init(_ review: LibraryImport? = nil) {
            reviewID = review?.reviewID
            ids = Set(review?.environments.map(\.id) ?? [])
        }

        private mutating func resetConsent() {
            trusted = false
            acknowledgedLink = false
        }

        public func canImport(_ review: LibraryImport) -> Bool {
            reviewID == review.reviewID && !ids.isEmpty && trusted
                && (mode == .link ? acknowledgedLink : review.copyIssue == nil)
                && ids == Set(review.environments.map(\.id))
        }
    }

    private let reviewID = UUID()
    public let source: Source
    public let home: URL
    public private(set) var environments: [Environment]
    public let alreadyImported: [String]
    public let unavailable: [String]
    public let reasons: [String: String]
    public private(set) var downloads: [EngineManifest]
    public var rendererDownloads: [RendererPackage] {
        var seen = Set<String>()
        return environments.flatMap(\.graphics).filter { seen.insert($0.id).inserted }
    }
    private let destination: PeatPaths
    private let freeBytes: Int64?

    public var fullCopyBytes: Int64? {
        let sizes = environments.compactMap { item -> Int64? in
            if case .full(let bytes) = item.copyMethod { return bytes }
            return nil
        }
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }

    public var copyIssue: String? {
        if environments.contains(where: { $0.copyMethod == nil }) {
            return L10n.translate("Peat could not determine the copy size. Check access to the selected folders.")
        }
        return spaceIssue(free: freeBytes)
    }

    func spaceIssue(free: Int64?) -> String? {
        guard let size = fullCopyBytes else { return nil }
        guard let free else { return L10n.translate("Peat could not check the available disk space.") }
        guard free < size else { return nil }
        return L10n.format("The copy needs %@. Only %@ is available.",
                           ByteCountFormatter.string(fromByteCount: size, countStyle: .file),
                           ByteCountFormatter.string(fromByteCount: free, countStyle: .file))
    }

    /// Retain the names and copy sizes the player saw. Unselected items must
    /// contribute neither engine downloads nor metadata to the transaction.
    public func selecting(_ ids: Set<String>) -> Self {
        var selected = self
        selected.environments = environments.filter { ids.contains($0.id) }
        let needed = Set(selected.environments.map(\.engine.id))
        selected.downloads = downloads.filter { needed.contains($0.id) }
        return selected
    }

    public init(source: Source, home: URL, destination: PeatPaths, forceFullCopy: Bool = false) throws {
        let fm = FileManager.default
        let root = home.standardizedFileURL.resolvingSymlinksInPath()
        try ImportPrefix.checkLocation(root, destination: destination)
        let entries: [URL]
        switch source {
        case .crossOver:
            entries = try CrossOverLibrary.entries(in: root)
        case .highball:
            let folder = PeatPaths(home: root).bottles
            try ImportPrefix.checkLocation(folder, destination: destination)
            guard fm.fileExists(atPath: folder.path) else {
                throw PeatError.failed(L10n.translate("Choose the Highball data folder that contains the bottles folder."))
            }
            entries = try BottleStore.entries(of: folder).filter { !$0.lastPathComponent.hasPrefix(".") }
            guard !entries.isEmpty else { throw PeatError.failed(L10n.translate("No Windows environments found in that Highball folder.")) }
        }

        let catalog = try BundledData.shared
        let renderers = RendererStore(paths: destination)
        let installed = try EngineStore(paths: destination).installedEngines(repair: false).map(\.manifest)
        let existing = fm.fileExists(atPath: destination.bottles.path) ? try BottleStore.entries(of: destination.bottles) : []
        let origins = ImportedSources(existing)
        var taken = Set(existing.map { $0.lastPathComponent.lowercased() })
        let target = ImportPrefix.existingParent(of: destination.bottles)
        var ready = [Environment](), skipped = [String](), invalid = [String](), needed = [EngineManifest]()
        var reasons = [String: String]()
        for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            let prefix = url.resolvingSymlinksInPath()
            do {
                guard source != .crossOver || !ImportPrefix.isLink(url) else {
                    throw PeatError.failed(L10n.translate("Shared and stub bottles cannot be imported."))
                }
                try ImportPrefix.checkLocation(prefix, destination: destination)
                let identity = try ImportPrefix.Identity(prefix)
                guard !origins.contains(prefix, identity),
                      !ready.contains(where: { $0.identity == identity }) else { skipped.append(name); continue }
                let engine: EngineManifest
                var bottle: Bottle
                let needsSetup: Bool
                let highballData: Data?
                switch source {
                case .highball:
                    try ImportPrefix.validate(prefix, source: source)
                    let data = try Data(contentsOf: Bottle.readableSettingsURL(in: url))
                    highballData = data
                    bottle = Bottle(url: url, settings: try JSONDecoder.peat.decode(BottleSettings.self, from: data))
                    guard bottle.settings.importOrigin == nil,
                          let match = Self.highballEngine(for: bottle, from: PeatPaths(home: root), installed: installed, catalog: catalog)
                    else { throw PeatError.failed(L10n.translate("No compatible Wine build is available.")) }
                    engine = match.target
                    needsSetup = match.needsSetup
                case .crossOver:
                    highballData = nil
                    engine = catalog.defaultEngine
                    guard engine.arch == "x86_64", engine.runs(onMacOS: EngineManifest.currentMacOS),
                          !catalog.isInstalledOnly(engine) else {
                        throw PeatError.failed(L10n.translate("No compatible Wine build is available."))
                    }
                    bottle = try CrossOverLibrary.load(prefix, engine: engine)
                    needsSetup = true
                }
                bottle.settings.name = name
                let copyMethod: CopyMethod?
                if !forceFullCopy && HomeMove.sameLocalVolume(prefix, target) {
                    copyMethod = .clone
                } else {
                    copyMethod = (try? ImportPrefix.copySize(prefix, source: source)).map { .full(bytes: $0) }
                    try Task.checkCancellation()
                }
                let launchers = GameLauncher.allCases.filter { $0.installedPin(in: bottle, insideDriveOnly: true) != nil }.map(\.name)
                let graphics = try renderers.setupPackages(for: engine, pins: bottle.settings.rendererPackages)
                    .filter { !renderers.installed($0) }
                let proposed = Self.proposeName(name, source: source, taken: &taken)
                if !(installed + needed).contains(where: { $0.id == engine.id }) { needed.append(engine) }
                ready.append(Environment(name: proposed, engine: engine, copyMethod: copyMethod,
                                         launchers: launchers, sharedFolders: ImportPrefix.sharedFolders(bottle),
                                         graphics: graphics,
                                         source: bottle, prefix: prefix, identity: identity, needsSetup: needsSetup,
                                         highballData: highballData))
            } catch is CancellationError { throw CancellationError() }
            catch {
                invalid.append(name)
                reasons[name] = (error as? PeatError)?.description ?? L10n.translate("Unreadable or incomplete Windows environment.")
            }
        }
        self.source = source
        self.home = root
        self.destination = destination
        self.freeBytes = Self.availableSpace(at: target)
        environments = ready
        alreadyImported = skipped
        unavailable = invalid
        downloads = needed
        self.reasons = reasons
    }

    private static func proposeName(_ name: String, source: Source, taken: inout Set<String>) -> String {
        let base = BottleStore.nameProblem(name) == nil ? name : BottleStore.safeName(fromTitle: name)
        var proposed = base
        var number = 1
        while !taken.insert(proposed.lowercased()).inserted {
            let suffix = number == 1 ? " (\(source.rawValue))" : " (\(source.rawValue) \(number))"
            proposed = String(base.prefix(64 - suffix.count)) + suffix
            number += 1
        }
        return proposed
    }

    /// Also recognize a moved original, so a disconnected link can be
    /// reconnected without creating a second reference to the same prefix.
    private struct ImportedSources {
        let paths: Set<String>
        let identities: Set<ImportPrefix.Identity>

        init(_ entries: [URL]) {
            let origins = entries.compactMap { try? Bottle.readSettings(in: $0).importOrigin }
            paths = Set(origins.map(\.path) + entries.map { $0.resolvingSymlinksInPath().path })
            identities = Set(origins.compactMap(\.identity))
        }

        func contains(_ prefix: URL, _ identity: ImportPrefix.Identity) -> Bool {
            paths.contains(prefix.path) || identities.contains(identity)
        }
    }

    static func availableSpace(at target: URL) -> Int64? {
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: target.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    public func checkReady(mode: Mode) throws {
        guard !environments.isEmpty else { throw PeatError.failed(L10n.translate("Select a Windows environment.")) }
        try ImportPrefix.checkLocation(home, destination: destination)
        try checkIdle()
        if mode == .copy {
            let target = ImportPrefix.existingParent(of: destination.bottles)
            if let issue = copyIssue ?? spaceIssue(free: Self.availableSpace(at: target)) { throw PeatError.failed(issue) }
            for item in environments {
                try Task.checkCancellation()
                switch item.copyMethod {
                case .clone:
                    guard HomeMove.sameLocalVolume(item.prefix, target) else { throw ReviewRequired.cloneUnavailable }
                case .full(let bytes):
                    guard try ImportPrefix.copySize(item.prefix, source: source) == bytes else { throw ReviewRequired.sizeChanged }
                case nil: throw ImportPrefix.changed
                }
            }
        }
        try validateSources()
    }

    private func checkIdle() throws {
        let running = source == .highball && RunningGames.current(paths: PeatPaths(home: home))?.isEmpty == false
        guard !running, !ImportPrefix.inUse(environments.map(\.prefix)) else {
            throw PeatError.failed(L10n.format("Quit %@ and its Windows programs before importing, then try again.", source.rawValue))
        }
    }

    private func validateSources() throws {
        let entries = ImportPrefix.exists(destination.bottles) ? try BottleStore.entries(of: destination.bottles) : []
        let imported = ImportedSources(entries)
        for item in environments {
            try Task.checkCancellation()
            try ImportPrefix.checkLocation(item.prefix, destination: destination)
            guard item.source.directory.resolvingSymlinksInPath().path == item.prefix.path,
                  try ImportPrefix.Identity(item.prefix) == item.identity,
                  !imported.contains(item.prefix, item.identity),
                  !ImportPrefix.exists(destination.bottle(item.name)) else { throw ImportPrefix.changed }
            switch source {
            case .crossOver:
                let current = try CrossOverLibrary.load(item.prefix, engine: item.engine)
                guard current.settings.windowsVersion == item.windows else { throw ImportPrefix.changed }
            case .highball:
                try ImportPrefix.validate(item.prefix, source: .highball)
                guard try Data(contentsOf: Bottle.readableSettingsURL(in: item.prefix)) == item.highballData else {
                    throw ImportPrefix.changed
                }
            }
        }
    }

    /// The caller installs only the selected catalog downloads. Stage all
    /// environments before publishing any, with settings in Peat in either mode.
    public func apply(mode: Mode, progress: (Int64) -> Void = { _ in }) throws {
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
            switch mode {
            case .copy:
                guard let method = item.copyMethod else { throw ImportPrefix.changed }
                try ImportPrefix.copy(item.prefix, to: folder, source: source, method: method, progress: progress)
            case .link:
                try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                try fm.createSymbolicLink(atPath: Bottle.link(in: folder, source: source).path, withDestinationPath: item.prefix.path)
            }
            var settings = item.source.settings
            // These are assigned by Peat at launch. Never carry an absolute
            // prefix from Highball into a pin or an independent duplicate.
            for key in ["WINEPREFIX", "PEAT_LINK_OWNER"] {
                settings.environment[key] = nil
                for id in settings.gameEnvironment.keys { settings.gameEnvironment[id]?[key] = nil }
                for i in settings.pins.indices { settings.pins[i].environment[key] = nil }
            }
            settings.name = item.name
            let origin = Origin(path: item.prefix.path, mode: mode, identity: item.identity)
            switch source {
            case .crossOver: settings.crossOver = origin
            case .highball: settings.highball = origin
            }
            if settings.engineID != item.engine.id {
                settings.engineID = item.engine.id
                settings.engineVersionPinned = false
                settings.engineAppDefaultsSynced = nil
            } else if catalog.engineFamilies.contains(where: {
                $0.contains(settings.engineID) && !$0.profiles.contains(settings.engineID)
            }) {
                settings.engineVersionPinned = true
            }
            let prefix = mode == .link ? Bottle.link(in: final, source: source) : final
            Self.rebasePins(&settings, from: [item.source.url, item.prefix], to: prefix)
            let bottle = Bottle(url: folder, settings: settings)
            try bottle.save()
            if item.needsSetup { try bottle.markImportSetupPending() }
            transfers.append((folder, final))
        }

        func publish(_ metadata: [ImportFile]) throws {
            try Task.checkCancellation()
            try validateSources()
            try checkIdle()
            var published = [URL]()
            var written = [ImportFile]()
            do {
                for transfer in transfers {
                    try Task.checkCancellation()
                    guard renamex_np(transfer.from.path, transfer.to.path, UInt32(RENAME_EXCL)) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    published.append(transfer.to)
                }
                for file in metadata {
                    try Task.checkCancellation()
                    try file.write()
                    written.append(file)
                }
                try Task.checkCancellation()
            } catch {
                for file in written.reversed() { file.undo() }
                for folder in published { _ = Purge.tree(at: folder) }
                throw error
            }
        }

        // CrossOver's Windows launchers do not use Highball's Legendary or history files.
        guard source == .highball else { return try publish([]) }
        let highball = PeatPaths(home: home)
        let epic = EpicStore(paths: paths)
        try EpicStore.withInstalledLock(epic.configDir) {
            var metadata = try epic.highballRecords(from: highball, environments: environments, mode: mode)
            let names = Dictionary(uniqueKeysWithValues: environments.map { ($0.id, $0.name) })
            if let history = try LibraryStore(paths: paths).importedHistory(from: highball, names: names) {
                metadata.append(history)
            }
            try publish(metadata)
        }
    }

    static func rebasePins(_ settings: inout BottleSettings, from roots: [URL], to prefix: URL) {
        for index in settings.pins.indices {
            let path = settings.pins[index].path
            for root in roots {
                if let relative = relative(path, under: root) {
                    settings.pins[index].path = prefix.appending(path: relative).path
                    break
                }
            }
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
