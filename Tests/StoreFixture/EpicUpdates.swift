import Foundation

func epicUpdates() throws {
    let requests = home.appending(path: "requests.jsonl")
    let previous = (try? String(contentsOf: requests, encoding: .utf8)) ?? ""
    try (previous + json(args) + "\n").write(to: requests, atomically: true, encoding: .utf8)
    let mode = (try? String(contentsOf: home.appending(path: "mode"), encoding: .utf8)) ?? ""
    var installed: [String: Record] = (try? read(installedFile)) ?? [:]
    let assets = config.appending(path: "assets.json")

    func markUpdatePending() throws {
        try create(config.appending(path: "highball-updates"))
        try Data("{}".utf8).write(to: config.appending(path: "highball-updates/game.json"))
    }

    switch args.first {
    case "list-installed":
        if mode == "wait-check", args.contains("--check-updates") {
            signal(SIGINT, SIG_IGN)
            try Data().write(to: home.appending(path: "check-started"))
            sleep(60)
        }
        if mode == "verbose-check" {
            // Write more than a pipe can hold before emitting the installed games JSON.
            log(String(repeating: "[cli] INFO: Refreshing assets\n", count: 16384))
        }
        if mode == "check-pending" { try markUpdatePending() }
        if mode == "offline" {
            log("[cli] ERROR: Login failed! Not checking for updates.")
        } else if flag("legendary/server.json") {
            try copy(config.appending(path: "server.json"), to: assets)
        }
        print(try json(Array(installed.values)))
    case "list-files":
        guard mode != "size-error", let manifest = value(after: "--manifest") else {
            log("size lookup failed")
            exit(1)
        }
        print(try String(contentsOfFile: manifest, encoding: .utf8))
    case "launch":
        if mode == "launch-pending" { try markUpdatePending() }
        print(try json(["game_directory": home.path, "game_executable": "Fallback.app/Contents/MacOS/game"]))
    case "update":
        switch mode {
        case "locked":
            print("[cli] CRITICAL: Failed to acquire installed data lock, only one instance of Legendary may install/import/move applications at a time.")
            return
        case "fail":
            print("[cli] ERROR: Update interrupted after writing files")
            exit(1)
        case "noop": return
        case "wait":
            try Data().write(to: home.appending(path: "started"))
            sleep(60)
        case "repair-findings", "repair-error":
            precondition(args.contains("--repair"))
            log("\rVerification progress: 10/100\r[cli] ERROR: File is missing: \"game/data/version.txt\"")
            log("\rVerification progress: 11/100\r[cli] ERROR: File does not match hash: \"game/data/archive.pak\"")
            log("[cli] ERROR: Verification failed, 1 file(s) corrupted, 1 file(s) are missing.")
        default: break
        }
        let app = args[1]
        let versions: [String: [Record]] = try read(assets)
        guard var record = installed[app], let platform = value(after: "--platform"),
              let version = versions[platform]?.first?["build_version"] as? String else { exit(2) }
        record["version"] = version
        record["needs_verification"] = false
        record["install_size"] = 7
        record["install_tags"] = [""]
        record["save_path"] = value(after: "--save-path") as Any? ?? NSNull()
        installed[app] = record
        try copy(config.appending(path: "manifest-files.json"),
                 to: config.appending(path: "manifests/\(app)_\(platform)_\(version).manifest"))
        try JSONSerialization.data(withJSONObject: installed).write(to: installedFile)
        try copy(installedFile, to: home.appending(path: "legendary-installed.json"))
        if mode == "repair-error" { log("[cli] CRITICAL: Not enough available disk space!") }
        log("[cli] INFO: Finished installation process in 0.01 seconds.")
    default: exit(2)
    }
}
