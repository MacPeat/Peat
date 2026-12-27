import Darwin
import Foundation

extension InstalledEngine {
    /// MetalVR consumes the matching Mullion build's shared textures. Never
    /// combine a downloaded overlay with a different Wine distribution.
    public var metalVR: MetalVRRuntime? {
        guard manifest.family == .metalSharp else { return nil }
        return MetalVRRuntime(engine: self)
    }
}

public struct MetalVRRuntime: Sendable {
    static var requirement: String {
        L10n.translate("MetalVR needs MetalSharp Wine + FEX or MetalSharp Wine + Rosetta with Mullion, the OpenXR runtime and the headset server.")
    }

    let server: URL
    let manifest: URL
    let mullion: URL

    fileprivate init?(engine: InstalledEngine) {
        let fm = FileManager.default
        let lib = engine.engineDir.appending(path: "lib")
        server = engine.binDir.appending(path: "metalvrd")
        let runtime = lib.appending(path: "metalvr/x86_64-windows")
        manifest = runtime.appending(path: "metalvr_openxr.json")
        mullion = lib.appending(path: engine.manifest.isNativeARM64 ? "mullion" : "dxmt")
        let arch = engine.manifest.isNativeARM64 ? "aarch64" : "x86_64"
        let windows = mullion.appending(path: "\(arch)-windows")
        let files = [server, manifest, runtime.appending(path: "metalvr_openxr.dll"),
                     mullion.appending(path: "\(arch)-unix/winemetal.so"),
                     windows.appending(path: "dxgi.dll"), windows.appending(path: "d3d11.dll"),
                     windows.appending(path: "d3d12.dll")]
        guard fm.isExecutableFile(atPath: server.path),
              files.allSatisfy({ ImportPrefix.isFile($0) && fm.isReadableFile(atPath: $0.path) }) else { return nil }
    }

    static let port = "37913"
    static func windowsPath(_ url: URL) -> String {
        "Z:" + url.path.replacingOccurrences(of: "/", with: "\\")
    }

    var environment: [String: String] {
        ["MULLION_METALVR": "1", "METALVR_PORT": Self.port,
         "DXMT_RUNTIME_DIR": mullion.path, "DXMT_WINEMETAL_UNIXLIB": "winemetal.so"]
    }

    public enum Driver: String, CaseIterable, Sendable {
        case alvr, rift, lighthouse, psvr2, sim

        public static func acceptsClient(_ client: String) -> Bool {
            let name = client.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && name.utf8.count <= 253 && !name.hasPrefix("-")
                && name.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains)
                && name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0)
                    || "._-".unicodeScalars.contains($0)) }
        }

        func arguments(trust: String, config: URL) throws -> [String] {
            var args = ["--driver", rawValue, "--port", MetalVRRuntime.port, "--config-dir", config.path]
            let name = trust.trimmingCharacters(in: .whitespacesAndNewlines)
            if self == .alvr {
                guard Self.acceptsClient(name) else {
                    throw PeatError.failed(L10n.translate("Enter the headset name shown in the ALVR client."))
                }
                args += ["--trust", name]
            } else if !name.isEmpty {
                throw PeatError.invalid("--trust is only available with the ALVR driver.")
            }
            return args
        }
    }
}

/// A live file lock lets the app and CLI share a server without relying on a
/// saved PID or contacting an arbitrary listener on the MetalVR port. A stale
/// file after a crash cannot authorize a launch.
struct MetalVRLock {
    private let file: URL

    // Keep the environment in place until the registration has been removed.
    static func session(in directory: URL) -> Self {
        Self(file: directory.appending(path: ".peat-metalvr.lock"))
    }

    // Only allow launches while both the listener and this engine's registry
    // entry are ready. Startup and shutdown hold just the session lock.
    static func ready(for bottle: Bottle) throws -> Self {
        let id = bottle.settings.engineID
        guard EngineManifest.isManifestName(id) else { throw PeatError.invalid("Invalid engine ID") }
        return Self(file: bottle.url.appending(path: ".peat-metalvr-\(id).ready"))
    }

    var held: Bool {
        let fd = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    func requireStopped() throws {
        if held {
            throw PeatError.failed(L10n.translate("Stop the MetalVR server before changing this environment."))
        }
    }

    func acquire() throws -> FileHandle {
        let fd = open(file.path, O_RDWR | O_CREAT | O_NONBLOCK | O_EXLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        if fd < 0, errno == EWOULDBLOCK {
            throw PeatError.failed(L10n.translate("A MetalVR server is already running."))
        }
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}

extension Bottle {
    public var metalVRReady: Bool { (try? MetalVRLock.ready(for: self).held) == true }
    public var metalVRInUse: Bool { MetalVRLock.session(in: url).held }

    public func requireMetalVRStopped() throws {
        try MetalVRLock.session(in: url).requireStopped()
    }
}

extension WineRunner {
    public func requireMetalVRServer(for renderer: Renderer?) throws {
        guard (renderer ?? bottle.settings.renderer) == .metalvr else { return }
        guard engine.metalVR != nil else { throw PeatError.failed(MetalVRRuntime.requirement) }
        guard engine.id == bottle.settings.engineID, bottle.metalVRReady else {
            throw PeatError.failed(L10n.format("Start the MetalVR server for %@ in Settings → Environments before playing, or choose another renderer.", bottle.name))
        }
    }
}
