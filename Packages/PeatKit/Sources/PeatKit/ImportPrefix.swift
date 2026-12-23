import Darwin
import Foundation

/// Filesystem rules shared by the read-only review and the staged copy.
enum ImportPrefix {
    struct Identity: Codable, Hashable, Sendable {
        let volume: String?
        let inode: UInt64

        init(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw changed }
            inode = info.st_ino
            volume = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? "device-\(info.st_dev)"
        }
    }

    static var changed: PeatError { .failed(L10n.translate("The library changed. Review the import again.")) }
    static var redirected: PeatError {
        .failed(L10n.translate("This environment has missing or redirected Windows files."))
    }

    private static func kind(_ url: URL) -> mode_t? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return info.st_mode & S_IFMT
    }

    static func exists(_ url: URL) -> Bool { kind(url) != nil }
    static func isLink(_ url: URL) -> Bool { kind(url) == S_IFLNK }
    static func isFile(_ url: URL) -> Bool { kind(url) == S_IFREG }
    static func isDirectory(_ url: URL) -> Bool { kind(url) == S_IFDIR }

    /// Some Wine builds use a different server socket directory. Check for
    /// Windows processes as well as an ordinary Wine server before copying.
    static func inUse(_ prefixes: [URL]) -> Bool {
        if prefixes.contains(where: { ProcessTable.liveServer(forPrefix: $0) != nil }) { return true }
        return !ProcessTable.matchingProcesses(in: prefixes) { argument in
            guard let argument else { return false }
            let name = (argument.lowercased() as NSString).lastPathComponent
            return name.hasSuffix(".exe") || name == "wine" || name == "wine64" ||
                name.contains("wineserver") || name.contains("wine-preloader")
        }.isEmpty
    }

    static func existingParent(of directory: URL) -> URL {
        var target = directory
        while !FileManager.default.fileExists(atPath: target.path), target.path != "/" { target.deleteLastPathComponent() }
        return target
    }

    private static func components(of url: URL) -> [String] {
        // Foundation can spell /private/tmp as /tmp only for existing paths.
        // Resolve the nearest real parent before comparing a first-run home.
        let path = url.standardizedFileURL
        let parent = existingParent(of: path)
        let remaining = path.pathComponents.dropFirst(parent.pathComponents.count)
        return (parent.resolvingSymlinksInPath().pathComponents + remaining).map { $0.lowercased() }
    }

    static func disjoint(_ a: URL, _ b: URL) -> Bool {
        let left = components(of: a)
        let right = components(of: b)
        return !left.starts(with: right) && !right.starts(with: left)
    }

    static func checkLocation(_ url: URL, destination: PeatPaths) throws {
        guard url.isFileURL, destination.unavailableConfiguredHome == nil,
              [destination.home, destination.bottles, destination.engines, EpicStore(paths: destination).configDir]
                .allSatisfy({ disjoint(url, $0) }) else {
            throw PeatError.failed(L10n.translate("Choose a library outside Peat’s data folder."))
        }
    }

    static func validate(_ url: URL, source: LibraryImport.Source) throws {
        guard isDirectory(url), isDirectory(url.appending(path: "drive_c")) else { throw redirected }
        for name in ["dosdevices", "drive_c/windows", "drive_c/windows/system32", "drive_c/windows/syswow64",
                     "drive_c/users", "drive_c/highball"] {
            let folder = url.appending(path: name)
            if exists(folder), !isDirectory(folder) { throw redirected }
        }
        for name in ["system.reg", "user.reg", "userdef.reg", "bottle.json", "gin.json"] {
            let file = url.appending(path: name)
            if exists(file), !isFile(file) { throw redirected }
        }
        let drive = url.appending(path: "dosdevices/c:")
        if exists(drive) || source == .crossOver {
            guard isLink(drive), drive.resolvingSymlinksInPath().path == url.appending(path: "drive_c").path else {
                throw redirected
            }
        }
        if source == .crossOver {
            let users = url.appending(path: "drive_c/users")
            let profile = users.appending(path: "crossover")
            let local = users.appending(path: NSUserName())
            if exists(profile), !isDirectory(profile) { throw redirected }
            if exists(local), !isDirectory(local),
               !(isLink(local) && isDirectory(profile) && local.resolvingSymlinksInPath().path == profile.path) {
                throw redirected
            }
            guard isFile(url.appending(path: "cxbottle.conf")),
                  !exists(url.appending(path: "bottle.json")), !exists(url.appending(path: "gin.json")),
                  !exists(url.appending(path: "cxstub.conf")) else {
                throw PeatError.failed(L10n.translate("Choose a complete CrossOver bottle with its own Windows drive."))
            }
        }
    }

    static func sharedFolders(_ bottle: Bottle) -> [String] {
        let devices = bottle.url.appending(path: "dosdevices")
        var names = Set<String>()
        for item in (try? BottleStore.entries(of: devices)) ?? [] where isLink(item) {
            let drive = item.lastPathComponent.lowercased()
            guard drive.count == 2, drive.hasSuffix(":"), drive != "c:", drive != "z:" else { continue }
            names.insert(drive.uppercased())
        }
        for user in UserFolders.userDirectories(driveC: bottle.driveC) where isDirectory(user) {
            for item in (try? BottleStore.entries(of: user)) ?? [] where isLink(item) {
                names.insert(item.lastPathComponent)
            }
        }
        // A second Steam library can live on Z: or behind a symlink even
        // without an extra drive mapping. Read only the local folder list.
        if let root = SteamLibrary.steamRoot(of: bottle) {
            let prefix = bottle.url.resolvingSymlinksInPath().path + "/"
            let apps = root.appending(path: "steamapps")
            if !apps.resolvingSymlinksInPath().path.hasPrefix(prefix) { names.insert("Steam · steamapps") }
            for path in ["steamapps/libraryfolders.vdf", "config/libraryfolders.vdf"] {
                let file = root.appending(path: path)
                guard isFile(file), file.resolvingSymlinksInPath().path.hasPrefix(prefix),
                      let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576,
                      let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for folder in SteamLibrary.libraryPaths(in: text) where !folder.lowercased().hasPrefix("c:") {
                    names.insert(folder)
                }
            }
        }
        return names.sorted()
    }

    static func entries(_ prefix: URL, source: LibraryImport.Source) throws -> [URL] {
        switch source {
        case .crossOver:
            return CrossOverLibrary.windowsEntries.map { prefix.appending(path: $0) }
        case .highball:
            return try BottleStore.entries(of: prefix).filter {
                !HomeMove.isEphemeral($0.lastPathComponent) && $0.lastPathComponent != Bottle.setupMarkerName
            }
        }
    }

    static func copySize(_ prefix: URL, source: LibraryImport.Source) throws -> Int64 {
        try entries(prefix, source: source).reduce(into: Int64(0)) { bytes, url in
            try Task.checkCancellation()
            if !isLink(url) { bytes += try HomeMove.tally(url).bytes }
        }
    }

    static func copy(_ prefix: URL, to folder: URL, source: LibraryImport.Source,
                     method: LibraryImport.CopyMethod, progress: (Int64) -> Void) throws {
        let fm = FileManager.default
        try validate(prefix, source: source)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var written: Int64 = 0
        for item in try entries(prefix, source: source) {
            try Task.checkCancellation()
            let target = folder.appending(path: item.lastPathComponent)
            if case .clone = method, !isLink(item) {
                do { try SteamGameCarryOver.cloneTree(item, target) }
                catch is POSIXError { throw LibraryImport.ReviewRequired.cloneUnavailable }
            } else {
                try HomeMove.copyTree(from: item, to: target, clone: false, wrote: { bytes in
                    written += bytes
                    progress(bytes)
                }, item: {})
            }
        }
        if case .full(let size) = method, written != size { throw LibraryImport.ReviewRequired.sizeChanged }
        try rebaseLinks(in: folder, original: prefix)
        if source == .crossOver { try CrossOverLibrary.prepareProfile(in: folder) }
    }

    /// Keep links inside the copy relative, including absolute C: mappings. Preserve Mac
    /// user folders and other drives without traversing them. Never edit the original.
    private static func rebaseLinks(in folder: URL, original: URL) throws {
        let fm = FileManager.default
        var failure: Error?
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                        errorHandler: { _, error in failure = error; return false }) else { throw changed }
        for case let file as URL in walker {
            try Task.checkCancellation()
            guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true else { continue }
            let target = try fm.destinationOfSymbolicLink(atPath: file.path)
            // The enumerator can return /private/var for a root under /var.
            // Its depth is independent of the spelling of the staging path.
            let depth = walker.level - 1
            let relative = file.pathComponents.suffix(walker.level).joined(separator: "/")
            let parent = original.appending(path: relative).deletingLastPathComponent()
            let path = target.hasPrefix("/") ? target : parent.path + "/" + target
            let normalized = (path as NSString).standardizingPath
            let replacement: String
            if relative == "dosdevices/c:" {
                replacement = "../drive_c"
            } else if normalized.hasPrefix(original.path + "/") || normalized == original.path {
                let suffix = normalized.dropFirst(original.path.count).drop(while: { $0 == "/" })
                replacement = String(repeating: "../", count: depth) + (suffix.isEmpty ? "." : String(suffix))
            } else {
                // A relative link to a sibling outside the prefix would silently point
                // somewhere else after the move. Keep its original external destination.
                replacement = target.hasPrefix("/") ? target : normalized
            }
            guard replacement != target else { continue }
            guard unlink(file.path) == 0 else { throw changed }
            try fm.createSymbolicLink(atPath: file.path, withDestinationPath: replacement)
        }
        if let failure { throw failure }
    }
}
