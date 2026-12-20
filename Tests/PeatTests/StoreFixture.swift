import Foundation

/// Run the test-only command as a real subprocess. Production code still exercises
/// the same argument handling, pipes, termination, and on-disk state changes.
enum StoreFixture: String {
    case epicSaves, epicUpdates, gogSaves, syncProbe

    private final class Token {}

    func install(at executable: URL) throws {
        let tool = Bundle(for: Token.self).bundleURL.appending(path: "Contents/Helpers/StoreFixture")
        try FileManager.default.copyItem(at: tool, to: executable)
        try rawValue.write(to: executable.appendingPathExtension("fixture"), atomically: true, encoding: .utf8)
    }
}
