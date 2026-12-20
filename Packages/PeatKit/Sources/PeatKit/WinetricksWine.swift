import Foundation

/// The wine winetricks starts. winetricks runs under /bin/bash, and with SIP on macOS drops every
/// DYLD_* variable before bash starts, so each wine process winetricks started had no library path.
/// The Wine 10 engines find their libraries without one and never showed it. The Wine 11 engines
/// open FreeType by name through that path, so every winetricks install on them ran without fonts.
/// A player's .NET 4.8 install on r23 printed that error over a thousand times while it crashed in
/// a loop until the Mac stopped answering (highball#241). On the M4 the same install finished on
/// r23 and r25 even without fonts (1,758 and 586 of those errors, no crash), so the loop's own
/// cause is not settled. Measured on the M4, 2026-10-23: one `cmd /c echo` on
/// x64-crossover26.3-r25 printed "cannot find the FreeType font library" 12 times started through
/// /bin/sh, and never when the variable reached wine.
///
/// The library paths travel under other names, and a small script puts them back right before it
/// starts the engine's wine: a variable the script sets itself reaches its child, since SIP only
/// drops the ones a protected program inherits.
public enum WinetricksWine {
    /// What a launch hands wine and winetricks lost on the way.
    static let carried = ["DYLD_FALLBACK_LIBRARY_PATH", "DYLD_FALLBACK_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH", "DYLD_FRAMEWORK_PATH"]
    static let keptPrefix = "HB_KEEP_"

    static let script = """
    #!/bin/sh
    # Peat: winetricks runs under /bin/bash, where SIP drops the DYLD_* variables. Put the
    # engine's library paths back, then start the engine's wine.
    for name in \(carried.joined(separator: " ")); do
      eval "value=\\${\(keptPrefix)$name-}"
      if [ -n "$value" ]; then export "$name=$value"; fi
    done
    exec "$HB_WINE" "$@"

    """

    /// The script, written under Peat's tools folder when it is missing or out of date.
    public static func installScript(in paths: PeatPaths) throws -> URL {
        let dir = paths.home.appending(path: "tools/winetricks-wine", directoryHint: .isDirectory)
        // Named wine in a folder of its own, so winetricks' name-based guesses (wine64 beside wine) still read it as wine.
        let file = dir.appending(path: "wine")
        let fm = FileManager.default
        if (try? String(contentsOf: file, encoding: .utf8)) != script {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(script.utf8).write(to: file, options: .atomic)
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    /// The environment for a winetricks run: WINE is the script, HB_WINE the engine's wine, and each
    /// library path is also under its HB_KEEP_ name. WINE_BIN stays the engine's wine, which
    /// winetricks only reads to tell the binary's architecture.
    public static func environment(_ env: [String: String], wine: URL, script: URL) -> [String: String] {
        var out = env
        for name in carried { if let value = env[name] { out[keptPrefix + name] = value } }
        out["HB_WINE"] = wine.path
        out["WINE"] = script.path
        return out
    }

    private static func toolFolders(in app: URL) -> [URL] {
        ["Contents/Resources/tools", "Contents/Helpers"].map {
            app.appending(path: $0, directoryHint: .isDirectory)
        }
    }

    /// The lipo shim and cabextract must precede system tools for winetricks.
    /// The standalone CLI can borrow an installed copy of the same edition.
    public static func pathWithTools(_ path: String?, installedApps: [URL]? = nil) -> String? {
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        var tools = [URL]()
        if let override = ProcessInfo.processInfo.environment["PEAT_TOOLS"], !override.isEmpty {
            tools = [URL(fileURLWithPath: override)].filter(exists)
        }
        if Bundle.main.bundleIdentifier == PeatIdentity.bundleID {
            tools += toolFolders(in: Bundle.main.bundleURL).filter(exists)
        }
        if tools.isEmpty {
            if let installedApps {
                tools = installedApps.filter(exists)
            } else {
                for app in InstalledPeat.apps() {
                    tools = toolFolders(in: app).filter(exists)
                    if !tools.isEmpty { break }
                }
            }
        }
        guard !tools.isEmpty else { return path }
        return (tools.map(\.path) + [path ?? ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
    }
}
