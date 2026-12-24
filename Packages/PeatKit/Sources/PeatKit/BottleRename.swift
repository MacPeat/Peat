import Foundation

extension BottleStore {
    /// The folder is the environment's identity. Change it in place, even for
    /// a case-only rename, without copying a drive or replacing another entry.
    public func rename(_ name: String, to rawName: String) throws -> Bottle {
        let target = rawName.trimmingCharacters(in: .whitespaces)
        if let problem = Self.nameProblem(target) { throw PeatError.failed(L10n.translate(problem)) }
        let requested = try Self.bottleURL(name, in: paths)
        let destination = try Self.bottleURL(target, in: paths)
        guard !ImportPrefix.isLink(requested) else {
            throw PeatError.failed(L10n.translate("Peat can’t rename an environment linked from another folder."))
        }
        // A CLI caller may have spelled the source with different capitalization.
        // Library IDs and paths must use the spelling on disk.
        let original = try requested.resourceValues(forKeys: [.nameKey]).name ?? name
        let source = try Self.bottleURL(original, in: paths)
        let bottle = try Bottle.load(source)
        guard original != target else { return bottle }
        try bottle.requireMetalVRStopped()
        guard !PrefixStops.isStopping(source), ProcessTable.processes(ofPrefix: source).isEmpty else {
            throw PeatError.failed(L10n.translate("Close all programs in this environment before renaming it."))
        }

        let roots = [source, source.resolvingSymlinksInPath()]
        var renamed = Bottle(url: destination, settings: bottle.settings)
        renamed.settings.name = target
        LibraryImport.rebasePins(&renamed.settings, from: roots, to: destination)

        let epic = EpicStore(paths: paths)
        func movedPath(_ path: String) -> String? {
            for root in roots {
                if let relative = LibraryImport.relative(path, under: root) {
                    return destination.appending(path: relative).path
                }
            }
            return nil
        }
        func commit() throws {
            var updates = try epic.renamedRecords(rebase: movedPath)
            if let history = try LibraryStore(paths: paths).renamedHistory(from: original, to: target, pins: bottle.settings.pins) {
                updates.append(history)
            }
            if let accounts = try ImportFile.edit(paths.home.appending(path: "steam-accounts.json"), { book in
                guard var seen = book["seen"] as? [String: Any], let games = seen.removeValue(forKey: original) else { return }
                seen[target] = games
                book["seen"] = seen
            }) {
                updates.append(accounts)
            }

            guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw PeatError.failed(L10n.translate("An environment with this name already exists.")) }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            var written = [ImportFile]()
            do {
                try Self.rebaseDrives(in: destination, from: roots)
                for update in updates {
                    try update.write()
                    written.append(update)
                }
                // Save last. A failed atomic write leaves the original settings intact.
                try renamed.save()
            } catch {
                for update in written.reversed() { update.undo() }
                guard renamex_np(destination.path, source.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw PeatError.failed(L10n.format("Peat couldn’t finish renaming the environment. Its files are in “%@”.", destination.path))
                }
                throw error
            }
        }
        if ImportPrefix.exists(epic.configDir) {
            try EpicStore.withInstalledLock(epic.configDir, commit)
        } else {
            try commit()
        }
        // The next launch may be offline, especially after a CLI rename.
        // This cache is disposable. A concurrent refresh must not undo the move.
        try? ImportFile.edit(paths.home.appending(path: "library-cache.json"), { cache in
            guard let installs = cache["epicInstalls"] as? [String: String] else { return }
            cache["epicInstalls"] = installs.mapValues { movedPath($0) ?? $0 }
        })?.write()
        return renamed
    }

    /// Wine normally maps C: to ../drive_c. Make absolute mappings inside
    /// this prefix relative too, so they also work if the move rolls back.
    /// Only inspect the drive links themselves, never walk a game library.
    private static func rebaseDrives(in destination: URL, from roots: [URL]) throws {
        let devices = destination.appending(path: "dosdevices")
        guard ImportPrefix.isDirectory(devices) else { return }
        let fm = FileManager.default
        for link in try entries(of: devices) where link.lastPathComponent.hasSuffix(":") && ImportPrefix.isLink(link) {
            let path = try fm.destinationOfSymbolicLink(atPath: link.path)
            guard let suffix = roots.lazy.compactMap({ LibraryImport.relative(path, under: $0) }).first else { continue }
            let temporary = devices.appending(path: ".peat-rename-\(UUID())")
            try fm.createSymbolicLink(atPath: temporary.path, withDestinationPath: "../\(suffix)")
            guard Darwin.rename(temporary.path, link.path) == 0 else {
                let code = errno
                _ = unlink(temporary.path)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }
    }
}

private extension EpicStore {
    /// Legendary stores absolute paths outside the prefix, including the
    /// records it may restore after an interrupted build switch.
    func renamedRecords(rebase: (String) -> String?) throws -> [ImportFile] {
        let files = [configDir.appending(path: "installed.json")] + switchesInFlight().map {
            switchesFolder.appending(path: $0).appending(path: "record.json")
        }
        return try files.compactMap { file in
            try ImportFile.edit(file) { records in
                for (id, value) in records {
                    guard var entry = value as? [String: Any] else { continue }
                    for key in ["install_path", "save_path"] {
                        guard let path = entry[key] as? String, let updated = rebase(path) else { continue }
                        entry[key] = updated
                        records[id] = entry
                    }
                }
            }
        }
    }
}

private extension ImportFile {
    /// Stage only changed records and keep fields owned by the other client.
    static func edit(_ url: URL, _ change: (inout [String: Any]) -> Void) throws -> ImportFile? {
        guard ImportPrefix.exists(url) else { return nil }
        let previous = try Data(contentsOf: url)
        guard let original = try JSONSerialization.jsonObject(with: previous) as? [String: Any] else {
            throw PeatError.invalid(url.lastPathComponent)
        }
        var updated = original
        change(&updated)
        guard !(original as NSDictionary).isEqual(to: updated) else { return nil }
        let data = try JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return ImportFile(url: url, previous: previous, data: data)
    }
}
