import Foundation

// Reproduce Legendary 0.21's manifest-only uninstall and newest-save-wins rules.
func epicSaves() throws {
    let debug = args.first == "-v"
    let command = Array(args.dropFirst(debug ? 1 : 0))
    let app = command[1]
    var installed: [String: Record] = try read(installedFile)
    if command[0] == "list-files" {
        guard let path = value(after: "--manifest") else { exit(1) }
        let names: [String] = try read(URL(fileURLWithPath: path))
        let items: [Record] = names.map { ["filename": $0, "sha_hash": "00", "install_tags": [], "file_size": 0, "flags": 0] }
        print(try json(items))
        return
    }
    guard var game = installed[app] else { return }
    if command[0] == "uninstall" {
        let manifest = config.appending(path: "manifests/\(app)_Windows_1.0.manifest")
        let names: [String] = (try? read(manifest)) ?? []
        let install = checked(URL(fileURLWithPath: game["install_path"] as! String))
        var directories: Set<URL> = [install]
        for name in names {
            let item = checked(install.appending(path: name))
            _ = unlink(item.path)
            var directory = item.deletingLastPathComponent()
            while directory.path.hasPrefix(install.path + "/") {
                directories.insert(directory)
                directory.deleteLastPathComponent()
            }
        }
        // Only remove directories left empty by the uninstall.
        for directory in directories.sorted(by: { $0.path.count > $1.path.count }) { _ = rmdir(directory.path) }
        installed[app] = nil
        try JSONSerialization.data(withJSONObject: installed).write(to: installedFile)
        return
    }

    guard command[0] == "sync-saves" else { exit(2) }
    func info(_ message: String) { print("[cli] INFO: \(message)") }
    let running = home.appending(path: "fake-running")
    if flag("fake-running") { try Data("yes".utf8).write(to: home.appending(path: "fake-overlap")) }
    try Data("1".utf8).write(to: running)
    defer { try? FileManager.default.removeItem(at: running) }
    if flag("fake-slow") { Thread.sleep(forTimeInterval: 0.5) }

    let indexFile = cloud.appending(path: "index.json")
    struct Entry: Codable { let name: String; let uploaded: Double }
    var index = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: indexFile))) ?? []
    let latest = index.max { $0.uploaded < $1.uploaded }
    info("Got \(latest == nil ? 0 : 1) remote save game(s)")
    info("Checking \"Game\" (\(app))")
    let folder: URL
    if let path = game["save_path"] as? String, !path.isEmpty {
        folder = checked(URL(fileURLWithPath: path))
    } else {
        let relative = try String(contentsOf: home.appending(path: "fake-save-path"), encoding: .utf8)
        let prefix = ProcessInfo.processInfo.environment["WINEPREFIX"]!
        folder = checked(URL(fileURLWithPath: prefix).appending(path: relative))
        info("Computed save path: \"\(folder.path)\"")
        try create(folder)
        game["save_path"] = folder.path
        installed[app] = game
        try JSONSerialization.data(withJSONObject: installed).write(to: installedFile)
    }

    let names = formatter("yyyy.MM.dd-HH.mm.ss'.manifest'")
    let dates = formatter("yyyy-MM-dd HH:mm:ss")
    let localFiles = try listing(folder)
    let local = localFiles.values.max()
    let remote = latest.flatMap { names.date(from: $0.name) }
    if local == nil, remote == nil { info("No cloud or local savegame found."); return }
    let localText = local.map(dates.string(from:)) ?? "N/A"
    let remoteText = remote.map(dates.string(from:)) ?? "N/A"
    if debug, local != nil, remote != nil {
        print("[Core] DEBUG: Local save date: \(localText)+00:00, Remote save date: \(remoteText)+00:00")
    }
    let forceUp = args.contains("--force-upload")
    let forceDown = args.contains("--force-download")
    let same = abs((local ?? .distantPast).timeIntervalSince(remote ?? .distantPast)) < 60
    if same && !(forceUp || forceDown) { info("Save game for \"Game\" is up to date, skipping..."); return }
    let newer = (remote ?? .distantPast) > (local ?? .distantPast)
    if !same {
        info(newer ? "Cloud save for \"Game\" is newer:" : "Local save for \"Game\" is newer")
        info("- Cloud save date: \(remoteText)")
        info("- Local save date: \(localText)")
    }
    if (newer && !forceUp) || forceDown {
        if args.contains("--skip-download") { info("Save game downloading is disabled, skipping..."); return }
        info("Downloading remote savegame...")
        print("[Core] INFO: Deleting old save files...")
        for name in localFiles.keys { try FileManager.default.removeItem(at: checked(folder.appending(path: name))) }
        if flag("fake-fail-download") {
            print("[Core] ERROR: Download failed, status code: 500")
        } else if let latest {
            let source = cloud.appending(path: latest.name)
            for name in try listing(source).keys {
                try copy(source.appending(path: name), to: folder.appending(path: name), date: remote)
            }
        }
        print("[Core] INFO: Successfully completed savegame download.")
    } else {
        if args.contains("--skip-upload") { info("Save game uploading is disabled, skipping..."); return }
        info("Uploading local savegame...")
        print("[Core] INFO: Starting upload...")
        if !flag("fake-fail-upload"), let local {
            let name = names.string(from: local)
            for path in localFiles.keys {
                try copy(folder.appending(path: path), to: cloud.appending(path: "\(name)/\(path)"))
            }
            index.append(Entry(name: name, uploaded: Date().timeIntervalSince1970 + Double(index.count)))
            try JSONEncoder().encode(index).write(to: indexFile)
        }
        print("[Core] INFO: Finished uploading savegame.")
    }
}
