import CryptoKit
import Foundation

/// Shared archive cache and verified extraction for independent installers.
public protocol PackageStore: Sendable {
    var paths: PeatPaths { get }
}

extension PackageStore {
    /// Downloads to `downloads/<basename>` and verifies SHA-256. Reuses a cached file if it verifies.
    ///
    /// Resumable and retried: the bytes land in `<basename>.partial` as they arrive, a retry asks
    /// for the rest with `Range` and `If-Range` on the ETag the first response carried, and up to
    /// three attempts with a short backoff run before the user sees anything. The checksum at the
    /// end stays the integrity backstop, so a bad resume can never install; a checksum failure
    /// discards the partial so the next attempt starts clean. A 60 s no-data timeout keeps a
    /// stalled connection from hanging forever.
    public func download(_ component: EngineManifest.Component, name: String, progress: DownloadProgress? = nil) async throws -> URL {
        try paths.ensure()
        // verify local archives too
        if component.url.isFileURL {
            let actual = try sha256(of: component.url)
            guard actual == component.sha256.lowercased() else {
                throw PeatError.checksumMismatch(file: component.url.lastPathComponent,
                    expected: component.sha256, actual: actual)
            }
            return component.url
        }
        let dest = try downloadFile(for: component.url)
        if FileManager.default.fileExists(atPath: dest.path), try sha256(of: dest) == component.sha256.lowercased() {
            return dest
        }
        // Named by checksum so two installs sharing a basename (or an asset that changed under
        // the same name) never append into each other's file.
        let partial = dest.appendingPathExtension("\(component.sha256.prefix(12)).partial")
        let etagFile = dest.appendingPathExtension("\(component.sha256.prefix(12)).etag")
        let expected = Int64(component.size ?? 0)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var lastError: Error?
        for attempt in 1...3 {
            do {
                try await fetch(component.url, into: partial, etagFile: etagFile, session: session) { received, total in
                    progress?(name, received, total > 0 ? total : expected)
                }
                lastError = nil
                break
            } catch {
                // A stop from the user is not a transient network failure: no retry, the
                // partial file stays for the next attempt.
                if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw error }
                lastError = error
                if attempt < 3 { try? await Task.sleep(for: .seconds([2, 5][attempt - 1])) }
                try Task.checkCancellation()   // a Stop during the backoff must not start another attempt
            }
        }
        if let lastError { throw lastError }

        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: partial, to: dest)
        try? FileManager.default.removeItem(at: etagFile)
        // Partials of other versions of the same file are dead weight once this one verified.
        if let siblings = try? FileManager.default.contentsOfDirectory(at: paths.downloads, includingPropertiesForKeys: nil) {
            for f in siblings where f.lastPathComponent.hasPrefix(dest.lastPathComponent + ".") && (f.pathExtension == "partial" || f.pathExtension == "etag") {
                try? FileManager.default.removeItem(at: f)
            }
        }
        let actual = try sha256(of: dest)
        guard actual == component.sha256.lowercased() else {
            try? FileManager.default.removeItem(at: dest)
            throw PeatError.checksumMismatch(file: dest.lastPathComponent, expected: component.sha256, actual: actual)
        }
        progress?(name, expected > 0 ? expected : 1, expected > 0 ? expected : 1)
        return dest
    }

    /// Where a download from `url` lands: `downloads/<its file name>`. The file there is replaced
    /// once the download finishes, so a URL whose path does not end in a file name is refused:
    /// "https://host/" named the downloads folder itself and "https://host/a/.." named Peat's
    /// home, and a recipe with either would have deleted it.
    public func downloadFile(for url: URL) throws -> URL {
        let name = url.lastPathComponent
        guard !name.isEmpty, !["/", ".", ".."].contains(name), !name.contains("/") else {
            throw PeatError.invalid("\(url.absoluteString) does not end in a file name to download")
        }
        return paths.downloads.appending(path: name, directoryHint: .notDirectory)
    }

    /// One attempt: append to `partial` from its current size when the server honours the range,
    /// restart from zero when it does not (or the ETag changed). Streams to disk, reporting every
    /// ~2 MB (the app once showed a blank sheet for a whole 270 MB download).
    func fetch(_ url: URL, into partial: URL, etagFile: URL, session: URLSession,
               onProgress: @escaping (Int64, Int64) -> Void) async throws {
        let fm = FileManager.default
        let have = (try? fm.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? 0
        let etag = try? String(contentsOf: etagFile, encoding: .utf8)
        var request = URLRequest(url: url)
        if let range = DownloadResume.rangeHeaders(partialBytes: have, etag: etag) {
            for (k, v) in range { request.setValue(v, forHTTPHeaderField: k) }
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw PeatError.invalid("no HTTP response for \(url.absoluteString)") }
        let decision = DownloadResume.decide(status: http.statusCode, partialBytes: have)
        switch decision {
        case .failed: throw PeatError.invalid("HTTP \(http.statusCode) for \(url.absoluteString)")
        case .restart: try? fm.removeItem(at: partial)
        case .append: break
        }
        if let newTag = http.value(forHTTPHeaderField: "ETag") { try? newTag.write(to: etagFile, atomically: true, encoding: .utf8) }
        if !fm.fileExists(atPath: partial.path) { fm.createFile(atPath: partial.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var written = decision == .append ? have : 0
        // A chunked response reports -1; then the caller's manifest size drives the bar.
        let total: Int64 = http.expectedContentLength < 0 ? 0 : (decision == .append ? have + http.expectedContentLength : http.expectedContentLength)
        var buffer = Data(); buffer.reserveCapacity(1 << 20)
        var lastReported: Int64 = written
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 20 {
                try handle.write(contentsOf: buffer); written += Int64(buffer.count); buffer.removeAll(keepingCapacity: true)
                if written - lastReported >= 2_000_000 { lastReported = written; onProgress(written, total) }
            }
        }
        if !buffer.isEmpty { try handle.write(contentsOf: buffer); written += Int64(buffer.count) }
        onProgress(written, total)
    }

    /// Non-nil, with the reason, when placing a directory at `dest` would take over a directory
    /// that already has contents. A single-file target and an empty or absent directory are fine.
    static func directoryCollision(at dest: URL, sourceIsDirectory: Bool) -> String? {
        guard sourceIsDirectory else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dest.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        let count = (try? FileManager.default.contentsOfDirectory(atPath: dest.path).count) ?? 0
        return count == 0 ? nil : "which already holds \(count) items"
    }

    func extract(_ archive: URL, component: EngineManifest.Component, name: String, into root: URL,
                 omitTemplateRenderers: Bool = false, notices: [String] = [], confineToSubtree: Bool = false) throws {
        guard let ex = component.extract else {
            // Plain file (e.g. winetricks script): copy into tools/.
            let tools = root.appending(path: "tools", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
            let dest = tools.appending(path: archive.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: archive, to: dest)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
            return
        }
        let scratch = root.appending(path: ".extract-\(name)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try ZstandardArchive.withTarFile(archive, in: root) { file in
            var arguments = ["-xf", file.path, "-C", scratch.path]
            if omitTemplateRenderers, let source = ex.subpath {
                arguments += ["--exclude", "\(source)/renderer"]
            }
            try Shell.run("/usr/bin/tar", arguments)
        }

        let source: URL
        if let sub = ex.subpath ?? ex.strip {
            source = scratch.appending(path: sub)
        } else {
            source = scratch
        }
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw PeatError.missing("\(ex.subpath ?? ex.strip ?? "") inside \(archive.lastPathComponent)")
        }
        if confineToSubtree {
            try Self.validateSubtree(source, in: scratch)
            for notice in notices {
                let info = try scratch.appending(path: notice).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else {
                    throw PeatError.invalid("Expected a regular \(notice) file")
                }
            }
        }
        // `into` names a directory (a whole overlay) or a single file: a component that replaces
        // one file another component installed, like a patched libMoltenVK.dylib on top of the
        // runtime's. A file target leaves the rest of the parent directory alone.
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir)
        let dest = root.appending(path: ex.into, directoryHint: isDir.boolValue ? .isDirectory : .notDirectory)
        if let why = Self.directoryCollision(at: dest, sourceIsDirectory: isDir.boolValue) {
            // highball#76: a directory component that lands on a directory another component
            // filled used to replace it wholesale (the first r7 candidate lost its whole Wine
            // tree this way and still reported "installed"). Refuse and say which.
            throw PeatError.invalid("component '\(name)' would replace \(ex.into), \(why). A component adds a directory of its own or replaces one file; to add a file to another component's directory, name that file as 'into'.")
        }
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: source, to: dest)
        // Some archives put required notices next to the selected subtree.
        for file in notices {
            try FileManager.default.moveItem(at: scratch.appending(path: file), to: dest.appending(path: file))
        }
        try? FileManager.default.removeItem(at: scratch)
    }

    /// An imported overlay can include framework links such as Versions/Current.
    /// After moving the selected subtree, every link must still stay inside it.
    private static func validateSubtree(_ source: URL, in scratch: URL) throws {
        let fm = FileManager.default
        let base = scratch.resolvingSymlinksInPath().standardizedFileURL.path
        let root = source.resolvingSymlinksInPath().standardizedFileURL.path
        let info = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true, root == base || root.hasPrefix(base + "/") else {
            throw PeatError.invalid("Renderer archive must contain a directory inside the extracted tree")
        }
        var failure: Error?
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        guard let entries = fm.enumerator(at: source, includingPropertiesForKeys: Array(keys), errorHandler: { _, error in
            failure = error
            return false
        }) else { throw PeatError.invalid("Unable to read the extracted renderer") }
        for case let file as URL in entries {
            let values = try file.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                let target = try fm.destinationOfSymbolicLink(atPath: file.path)
                guard EngineManifest.isManifestPath(target), file.resolvingSymlinksInPath().path.hasPrefix(root + "/") else {
                    throw PeatError.invalid("Unsafe link inside renderer archive")
                }
            } else if values.isRegularFile != true && values.isDirectory != true {
                throw PeatError.invalid("Unexpected file type inside renderer archive")
            }
        }
        if let failure { throw failure }
    }

    public func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
