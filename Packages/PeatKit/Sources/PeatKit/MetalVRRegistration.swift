import Foundation

/// Windows OpenXR loaders ignore XR_RUNTIME_JSON in elevated processes,
/// including Wine's default context. Use the prefix's 64-bit registry view.
struct MetalVRRegistration: Sendable {
    let runner: WineRunner
    let manifest: URL
    private let prefix: ImportPrefix.Identity
    private static let root = #"HKEY_LOCAL_MACHINE\Software\Khronos"#
    private static let key = root + #"\OpenXR\1"#
    private static let name = "ActiveRuntime"

    enum Value: Equatable { case missing, matching, other }

    init(runner: WineRunner, manifest: URL) throws {
        self.runner = runner
        self.manifest = manifest
        prefix = try ImportPrefix.Identity(runner.bottle.url.resolvingSymlinksInPath())
    }

    /// The export is UTF-16. reg query's console output can lose characters
    /// in an engine path, and system.reg can lag behind a running wineserver.
    static func value(in export: String, manifest: URL) throws -> Value {
        let expected = MetalVRRuntime.windowsPath(manifest).replacingOccurrences(of: "\\", with: "\\\\")
        var foundRoot = false
        var inKey = false
        for line in export.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                if line.caseInsensitiveCompare("[\(root)]") == .orderedSame { foundRoot = true }
                inKey = line.caseInsensitiveCompare("[\(key)]") == .orderedSame
            } else if inKey, line.lowercased().hasPrefix("\"activeruntime\"=") {
                return line.caseInsensitiveCompare("\"\(name)\"=\"\(expected)\"") == .orderedSame ? .matching : .other
            }
        }
        guard foundRoot else { throw PeatError.failed(L10n.translate("Peat could not read the OpenXR registry settings.")) }
        return .missing
    }

    private func reg(_ arguments: [String]) async throws {
        // Never let Wine recreate a prefix that was moved or deleted while
        // playing, or remove a value from a replacement at the same path.
        guard (try? ImportPrefix.Identity(runner.bottle.url.resolvingSymlinksInPath())) == prefix else {
            throw PeatError.failed(L10n.translate("The environment changed while MetalVR was running. Check its OpenXR settings."))
        }
        // Use Wine's ordinary maintenance mode. The server is not ready yet
        // on setup, and the renderer can be unavailable during cleanup.
        let result = try await runner.run(["reg"] + arguments + ["/reg:64"], renderer: .wined3d,
                                          extraEnvironment: ["WINEPREFIX": runner.bottle.url.path], label: "metalvr-reg")
        guard result.exitStatus == 0 else {
            throw PeatError.processFailed(command: "reg \(arguments[0])", status: result.exitStatus, output: result.log.path)
        }
    }

    private func current() async throws -> Value {
        // Both MetalSharp builds populate Khronos at wineboot. Require a
        // successful read of the parent before treating a missing key as free.
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).reg")
        defer { try? FileManager.default.removeItem(at: file) }
        try await reg(["export", Self.root, MetalVRRuntime.windowsPath(file), "/y"])
        return try Self.value(in: String(contentsOf: file, encoding: .utf16), manifest: manifest)
    }

    /// The caller owns cleanup only if it created the value.
    func activate() async throws -> Bool {
        switch try await current() {
        case .matching: return false
        case .other:
            throw PeatError.failed(L10n.translate("This environment already uses another OpenXR runtime. Choose a separate environment for MetalVR."))
        case .missing:
            try await reg(["add", Self.key, "/v", Self.name, "/t", "REG_SZ",
                           "/d", MetalVRRuntime.windowsPath(manifest), "/f"])
            return true
        }
    }

    func deactivate() async throws {
        guard try await current() == .matching else { return }
        try await reg(["delete", Self.key, "/v", Self.name, "/f"])
    }
}
