import Darwin
import Foundation

extension ImportPrefix {
    /// A vendor's Wine server can use a different socket directory. Check for
    /// Windows processes as well as an ordinary Wine server before importing.
    static func inUse(_ prefixes: [URL]) -> Bool {
        if prefixes.contains(where: { ProcessTable.liveServer(forPrefix: $0) != nil }) { return true }
        return !windowsProcesses(in: prefixes).isEmpty
    }

    static func windowsProcesses(in prefixes: [URL]) -> [URL: [(pid: pid_t, environment: [String: String])]] {
        ProcessTable.matchingProcesses(in: prefixes) { argument in
            guard let argument else { return false }
            let name = (argument.lowercased() as NSString).lastPathComponent
            return name.hasSuffix(".exe") || name == "wine" || name == "wine64" ||
                name.contains("wineserver") || name.contains("wine-preloader")
        }
    }
}

extension Bottle {
    static let setupMarkerName = ".peat-import-setup"
    var setupMarker: URL { directory.appending(path: Self.setupMarkerName) }

    /// Keep this marker in the local wrapper, never in the linked installation.
    /// A stale settings save cannot re-enable setup or clear a failed attempt.
    public var needsImportSetup: Bool { ImportPrefix.exists(setupMarker) }

    func markImportSetupPending() throws {
        try Data().write(to: setupMarker, options: .withoutOverwriting)
    }

    func validateLink() throws {
        guard let source = settings.linkedSource, let origin = settings.importOrigin else { return }
        let target = URL(fileURLWithPath: origin.path, isDirectory: true)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == origin.path,
              target.resolvingSymlinksInPath().path == origin.path,
              ImportPrefix.isDirectory(target),
              origin.identity == nil || (try? ImportPrefix.Identity(target)) == origin.identity else {
            throw PeatError.failed(L10n.format("The linked %@ environment is unavailable. Reconnect it in Settings → Environments.", source.rawValue))
        }
        try ImportPrefix.validate(target, source: source)
    }

    /// The macOS Wine installation is separate but a linked prefix shares
    /// its server. Never join or kill a server owned by the other application.
    public func checkLinkAccess() throws {
        guard let source = settings.linkedSource else { return }
        try validateLink()
        let conflict = PeatError.failed(L10n.format("Close the Windows programs in %@ before using this environment in Peat.", source.rawValue))
        if let server = ProcessTable.liveServer(forPrefix: url) {
            guard let environment = ProcessTable.commandLineAndEnvironment(of: server)?.environment,
                  ownsSession(environment) else { throw conflict }
        } else if let processes = ImportPrefix.windowsProcesses(in: [url])[url],
                  processes.contains(where: { !ownsSession($0.environment) }) {
            throw conflict
        }
    }

    func ownsSession(_ environment: [String: String]) -> Bool {
        environment["PEAT_LINK_OWNER"] == directory.path || environment["WINEPREFIX"] == url.path
    }
}

extension BottleStore {
    /// Re-read the wrapper even when the target is missing. A replaced local
    /// environment must never be deleted by a stale Remove Link dialog.
    public func removeLink(_ name: String, source: LibraryImport.Source) throws {
        let directory = try Self.bottleURL(name, in: paths)
        guard ImportPrefix.isDirectory(directory),
              try Bottle.readSettings(in: directory).linkedSource == source else { throw ImportPrefix.changed }
        try delete(name)
    }

    /// A missing target must still have a removable local entry. Reconnecting
    /// accepts the original folder at a new path, never a lookalike replacement.
    public func reconnect(_ name: String, to selected: URL) throws {
        let directory = try Self.bottleURL(name, in: paths)
        guard ImportPrefix.isDirectory(directory) else { throw ImportPrefix.changed }
        var settings = try Bottle.readSettings(in: directory)
        guard let source = settings.linkedSource, let old = settings.importOrigin else { throw ImportPrefix.changed }
        let target = selected.standardizedFileURL.resolvingSymlinksInPath()
        try ImportPrefix.checkLocation(target, destination: paths)
        let identity = try ImportPrefix.Identity(target)
        guard old.identity == identity || (old.identity == nil && old.path == target.path) else {
            throw PeatError.failed(L10n.translate("Select the original Windows environment. Import a different one as a new environment."))
        }
        try ImportPrefix.validate(target, source: source)
        guard !ImportPrefix.inUse([target]) else {
            throw PeatError.failed(L10n.format("Quit %@ and its Windows programs before importing, then try again.", source.rawValue))
        }
        switch source {
        case .crossOver:
            _ = try CrossOverLibrary.load(target, engine: BundledData.shared.defaultEngine)
            settings.crossOver = .init(path: target.path, mode: .link, identity: identity)
        case .highball:
            guard try Bottle.load(target).settings.importOrigin == nil else { throw ImportPrefix.changed }
            settings.highball = .init(path: target.path, mode: .link, identity: identity)
        }
        settings.name = name
        let wrapper = Bottle(url: directory, settings: settings)
        let fm = FileManager.default
        let link = wrapper.url
        let scratch = directory.appending(path: ".reconnect-\(UUID().uuidString)")
        guard !ImportPrefix.exists(link) || ImportPrefix.isLink(link) else { throw ImportPrefix.changed }
        try fm.createSymbolicLink(atPath: scratch.path, withDestinationPath: target.path)
        defer { _ = unlink(scratch.path) }
        let existing = ImportPrefix.isLink(link)
        let flags = UInt32(existing ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(scratch.path, link.path, flags) == 0 else { throw ImportPrefix.changed }
        do {
            try wrapper.validateLink()
            try wrapper.save()
        } catch {
            if existing { _ = renamex_np(scratch.path, link.path, UInt32(RENAME_SWAP)) }
            else { _ = unlink(link.path) }
            throw error
        }
    }

    public func linkedCopyMethod(for bottle: Bottle, forceFull: Bool = false) throws -> LibraryImport.CopyMethod {
        guard let source = bottle.settings.linkedSource else { throw ImportPrefix.changed }
        try bottle.validateLink()
        let prefix = bottle.url.resolvingSymlinksInPath()
        try ImportPrefix.checkLocation(prefix, destination: paths)
        guard !ImportPrefix.inUse([prefix]) else {
            throw PeatError.failed(L10n.translate("Close all Windows programs in this environment before copying it."))
        }
        if !forceFull && HomeMove.sameLocalVolume(prefix, paths.bottles) { return .clone }
        let bytes = try ImportPrefix.copySize(prefix, source: source)
        guard let free = LibraryImport.availableSpace(at: paths.bottles), free >= bytes else {
            throw PeatError.failed(L10n.translate("There is not enough space to copy this environment."))
        }
        return .full(bytes: bytes)
    }

    func duplicateLinked(_ bottle: Bottle, as name: String, source: LibraryImport.Source,
                         reviewed: LibraryImport.CopyMethod?) throws -> Bottle {
        let method = try linkedCopyMethod(for: bottle, forceFull: reviewed != nil && reviewed != .clone)
        if let reviewed, reviewed != method { throw LibraryImport.ReviewRequired.sizeChanged }
        let prefix = bottle.url.resolvingSymlinksInPath()
        let stage = paths.bottles.appending(path: ".duplicate-\(UUID().uuidString)", directoryHint: .isDirectory)
        let destination = paths.bottle(name)
        defer { _ = Purge.tree(at: stage) }
        try ImportPrefix.copy(prefix, to: stage, source: source, method: method, progress: { _ in })
        var settings = bottle.settings
        settings.highball = nil
        settings.crossOver = nil
        settings.name = name
        LibraryImport.rebasePins(&settings, from: [bottle.url, prefix], to: destination)
        let copy = Bottle(url: stage, settings: settings)
        try copy.save()
        if bottle.needsImportSetup { try copy.markImportSetupPending() }
        try Task.checkCancellation()
        try bottle.validateLink()
        guard !ImportPrefix.inUse([prefix]),
              renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else { throw ImportPrefix.changed }
        return Bottle(url: destination, settings: settings)
    }
}
