import Foundation

/// CrossOver stores Windows data and Mac launch instructions alongside each other.
/// Only the former belongs to Peat. Read one known value from the [Bottle] section,
/// never an engine path, environment variables, launch commands, or hooks.
public enum CrossOverLibrary {
    public static var defaultHome: URL {
        URL.applicationSupportDirectory.appending(path: "CrossOver/Bottles", directoryHint: .isDirectory)
    }

    static let windowsEntries = ["drive_c", "dosdevices", "system.reg", "user.reg", "userdef.reg"]

    /// Peat's Wine uses the Mac login name. Without this relative alias it
    /// creates a second profile and games lose sight of CrossOver's AppData.
    /// Only write into a staged copy or during explicitly approved linked setup.
    static func prepareProfile(in prefix: URL, login: String = NSUserName()) throws {
        let users = prefix.appending(path: "drive_c/users")
        let profile = users.appending(path: "crossover")
        guard ImportPrefix.isDirectory(users), ImportPrefix.isDirectory(profile),
              !login.isEmpty, !login.contains("/"), login != ".", login != ".." else { return }
        let local = users.appending(path: login)
        guard !ImportPrefix.exists(local) else { return }
        try FileManager.default.createSymbolicLink(atPath: local.path, withDestinationPath: "crossover")
    }

    static func entries(in home: URL) throws -> [URL] {
        let config = home.appending(path: "cxbottle.conf")
        if ImportPrefix.exists(config) { return [home] }
        let bottles = home.appending(path: "Bottles", directoryHint: .isDirectory)
        let folder = ImportPrefix.isDirectory(bottles) ? bottles : home
        guard ImportPrefix.isDirectory(folder) else {
            throw PeatError.failed(L10n.translate("Choose the CrossOver Bottles folder or an individual bottle."))
        }
        let entries = try BottleStore.entries(of: folder).filter {
            !$0.lastPathComponent.hasPrefix(".") &&
                (ImportPrefix.isDirectory($0) || ImportPrefix.isLink($0))
        }
        guard !entries.isEmpty else {
            throw PeatError.failed(L10n.translate("No CrossOver bottles found. Choose the Bottles folder or an individual bottle."))
        }
        return entries
    }

    static func load(_ prefix: URL, engine: EngineManifest) throws -> Bottle {
        try ImportPrefix.validate(prefix, source: .crossOver)
        let version = try windowsVersion(in: prefix)
        for file in ["system.reg", "user.reg", "userdef.reg"] {
            let url = prefix.appending(path: file)
            guard ImportPrefix.isFile(url), let header = try? read(url, limit: 1024),
                  header.hasPrefix("WINE REGISTRY Version 2"),
                  header.split(whereSeparator: \.isNewline).contains("#arch=win64") else {
                throw PeatError.failed(L10n.translate("Missing or incompatible 64-bit Windows registry."))
            }
        }
        let windows = prefix.appending(path: "drive_c/windows")
        let x64 = windows.appending(path: "system32/ntdll.dll")
        let x86 = windows.appending(path: "syswow64/ntdll.dll")
        guard ImportPrefix.isFile(x64), ImportPrefix.isFile(x86),
              PEExportName.machine(at: x64) == 0x8664, PEExportName.machine(at: x86) == 0x014c else {
            throw PeatError.failed(L10n.translate("This bottle needs both 64-bit and 32-bit Windows system files."))
        }
        var settings = BottleSettings(name: prefix.lastPathComponent, engineID: engine.id)
        settings.windowsVersion = version
        return Bottle(url: prefix, settings: settings)
    }

    private static func read(_ file: URL, limit: Int) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return String(decoding: try handle.read(upToCount: limit) ?? Data(), as: UTF8.self)
    }

    private static func windowsVersion(in prefix: URL) throws -> WindowsVersion {
        let config = prefix.appending(path: "cxbottle.conf")
        guard ImportPrefix.isFile(config) else {
            throw PeatError.failed(L10n.translate("Missing CrossOver bottle settings."))
        }
        let configText = try read(config, limit: 256 * 1024)
        var bottle = false
        var template: String?
        func field(_ part: Substring) -> String {
            part.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
        }
        for raw in configText.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { bottle = line.lowercased() == "[bottle]"; continue }
            guard bottle, !line.hasPrefix(";"), !line.hasPrefix("#") else { continue }
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            switch field(pair[0]) {
            case "template": template = field(pair[1])
            case "sharedbottle", "basebottle", "stub", "isstub":
                if !["", "0", "false", "n", "no"].contains(field(pair[1])) {
                    throw PeatError.failed(L10n.translate("Shared and stub bottles cannot be imported."))
                }
            default: break
            }
        }
        switch template {
        case "win10_64": return .win10
        case "win11_64": return .win11
        default: throw PeatError.failed(L10n.translate("Only 64-bit Windows 10 and 11 CrossOver bottles are supported."))
        }
    }
}
