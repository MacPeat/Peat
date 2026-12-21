import Foundation

// Only runs from a temporary copy installed by the tests.
let executable = URL(fileURLWithPath: CommandLine.arguments[0])
let fixture = try String(contentsOf: executable.appendingPathExtension("fixture"), encoding: .utf8)
let home = executable.deletingLastPathComponent().deletingLastPathComponent()
let root = fixture == "epicUpdates" ? home : home.deletingLastPathComponent()
let args = Array(CommandLine.arguments.dropFirst())
let cloud = home.appending(path: "fake-cloud")
let config = home.appending(path: "legendary")
let installedFile = config.appending(path: "installed.json")
typealias Record = [String: Any]

func value(after flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func checked(_ url: URL) -> URL {
    let path = url.resolvingSymlinksInPath().path
    let base = root.resolvingSymlinksInPath().path
    // GOGSaves requests a cloud listing in its own empty temporary directory.
    let listing = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/highball-listing-"
    precondition(path == base || path.hasPrefix(base + "/") || (fixture == "gogSaves" && path.hasPrefix(listing)),
                 "Unexpected fixture path \(path)")
    return url
}

func read<T>(_ file: URL) throws -> T {
    guard let value = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return value
}

func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]), as: UTF8.self)
}

func flag(_ name: String) -> Bool { FileManager.default.fileExists(atPath: home.appending(path: name).path) }

func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func create(_ directory: URL) throws {
    try FileManager.default.createDirectory(at: checked(directory), withIntermediateDirectories: true)
}

func copy(_ src: URL, to dest: URL, date: Date? = nil) throws {
    try create(dest.deletingLastPathComponent())
    try Data(contentsOf: src).write(to: checked(dest))
    if let date { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: dest.path) }
}

func listing(_ directory: URL) throws -> [String: Date] {
    var result = [String: Date]()
    for path in (try? FileManager.default.subpathsOfDirectory(atPath: directory.path)) ?? [] {
        let item = try directory.appending(path: path).resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
        if item.isRegularFile == true { result[path] = item.contentModificationDate }
    }
    return result
}

func formatter(_ format: String, local: Bool = false) -> DateFormatter {
    let output = DateFormatter()
    output.locale = Locale(identifier: "en_US_POSIX")
    output.timeZone = local ? .current : TimeZone(secondsFromGMT: 0)
    output.dateFormat = format
    return output
}

switch fixture {
case "epicSaves": try epicSaves()
case "epicUpdates": try epicUpdates()
case "gogSaves": try gogSaves()
case "syncProbe":
    // Keep an ordinary, non-platform child alive until the test closes its pipe.
    FileHandle.standardOutput.write(Data([1]))
    _ = try FileHandle.standardInput.read(upToCount: 1)
default: exit(2)
}
