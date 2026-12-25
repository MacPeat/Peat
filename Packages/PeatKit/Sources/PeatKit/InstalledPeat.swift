import Foundation
import CoreServices

/// The Peat.app copies on this Mac, for code that runs outside the app, such as a CLI built
/// from source that borrows the app's cabextract or its signed Wine loader. The usual places come
/// first, then every other copy Launch Services knows by bundle id, wherever it was put: an app in
/// /Applications/#emu was never found when only /Applications and ~/Applications were looked in
/// (highball-db#941).
public enum InstalledPeat {
    public static let bundleID = PeatIdentity.bundleID

    /// A command installed as a symlink can have its bin directory as Bundle.main's URL.
    /// Resolve the executable so Play and the Wine loader use the same copy of Peat.
    public static func enclosingApp(executable: URL? = Bundle.main.executableURL) -> URL? {
        guard let executable else { return nil }
        var directory = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        while directory.path != "/" {
            if directory.pathExtension == "app" { return directory }
            directory.deleteLastPathComponent()
        }
        return nil
    }

    public static func apps() -> [URL] {
        var urls = [URL(fileURLWithPath: "/Applications/\(PeatIdentity.name).app"),
                    FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications/\(PeatIdentity.name).app")]
        if let found = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL] {
            urls += found
        }
        var seen = Set<String>()
        return urls.map(\.standardizedFileURL).filter {
            FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.path).inserted
        }
    }
}
