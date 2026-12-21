import Foundation

/// Shared, versioned Wine overlays live outside engines and prefixes.
/// Only packages from Peat's pinned catalog can enter this store.
public struct RendererStore: PackageStore {
    public let paths: PeatPaths

    public init(paths: PeatPaths = PeatPaths()) { self.paths = paths }

    func directory(_ package: RendererPackage) -> URL {
        paths.renderers.appending(path: package.id, directoryHint: .isDirectory)
    }

    public func installed(_ package: RendererPackage) -> Bool {
        let root = directory(package)
        return FileManager.default.fileExists(atPath: root.appending(path: "\(package.mode.rawValue)/wine").path)
    }

    /// Environment setup is the consumer of the standard renderer packages.
    /// Downloading an engine alone never installs, changes or removes them.
    public func prepare(for manifest: EngineManifest, pins: [String: String] = [:],
                        progress: DownloadProgress? = nil) async throws {
        guard manifest.family == .wine else { return }
        let compatible = manifest.compatibleRenderers(in: try BundledData.shared.rendererPackages)
        // A pinned version replaces its standard download. An incompatible
        // environment pin is dropped on an explicit engine switch.
        let selected = compatible.filter { pins[$0.mode.rawValue] == $0.id }
        let pinned = Set(selected.map(\.mode))
        for package in selected + compatible.filter({ $0.isStandard && !pinned.contains($0.mode) }) {
            try await install(package, progress: progress)
        }
    }

    public func install(_ package: RendererPackage, progress: DownloadProgress? = nil) async throws {
        if installed(package) { return }
        let fm = FileManager.default
        let staging = paths.renderers.appending(path: ".\(UUID().uuidString).partial", directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let sorted = package.components.sorted {
            ($0.value.order ?? 0, $0.key) < ($1.value.order ?? 0, $1.key)
        }
        for (role, component) in sorted {
            try Task.checkCancellation()
            let archive = try await download(component, name: role, progress: progress)
            let gptk = role == "d3dmetal" && component.extract?.subpath == "redist/lib"
            try extract(archive, component: component, name: role, into: staging,
                        notices: gptk ? ["License.rtf", "Acknowledgements.rtf"] : [])
            if gptk {
                // In addition to the catalog checksum, require Apple's signature
                // on the native components before publishing the shared overlay.
                let external = staging.appending(path: "renderers/d3dmetal/external")
                for library in ["D3DMetal.framework", "libd3dshared.dylib", "CrossArchitecture.framework"] {
                    try Shell.run("/usr/bin/codesign", ["--verify", "--strict", "-R=anchor apple",
                                                        external.appending(path: library).path])
                }
            }
        }

        let root = staging.appending(path: "renderers")
        if package.mode == .d3dmetal {
            try Self.prepareTimestampShim(in: root, arch: package.release.architecture)
        }
        if package.components["metalvulkan-wine"] != nil {
            try MetalVulkanOverlay.assemble(in: staging)
        }
        if package.mode == .winemetalgl {
            // Use the supplied Wine module and both forwarders. Keep all
            // changes within the package, including Wine's builtin marker.
            let folder = root.appending(path: "winemetalgl")
            let wine = folder.appending(path: "wine")
            try fm.moveItem(at: folder.appending(path: "module"), to: wine)
            for arch in ["x86_64", "i386"] {
                let dll = wine.appending(path: "\(arch)-windows/opengl32.dll")
                try Self.installBuiltin(from: dll, to: dll)
            }
        }
        guard fm.fileExists(atPath: root.appending(path: "\(package.mode.rawValue)/wine").path) else {
            throw PeatError.missing("Wine overlay in \(package.id)")
        }
        try Task.checkCancellation()
        // Publish the completed directory in one move. Never replace a live version.
        do { try fm.moveItem(at: root, to: directory(package)) }
        catch { if !installed(package) { throw error } }
    }

    /// Wine recognises builtin modules by the marker in the PE DOS stub.
    /// These are overlay copies of redistributable DLLs in the staging tree.
    static func installBuiltin(from source: URL, to destination: URL) throws {
        var data = try Data(contentsOf: source)
        guard data.count >= 0x60, data.prefix(2) == Data("MZ".utf8), PEExportName.read(data) != nil else {
            throw PeatError.invalid("Malformed Wine overlay library \(source.lastPathComponent)")
        }
        let marker = Data("Wine builtin DLL".utf8) + Data(repeating: 0, count: 16)
        data.replaceSubrange(0x40..<0x60, with: marker)
        try data.write(to: destination, options: .atomic)
    }

    /// Prepare one matching shim per D3DMetal release. Relative links survive
    /// staging, moving the Peat home, and deleting any particular Wine engine.
    private static func prepareTimestampShim(in root: URL, arch: String) throws {
        let pe = EngineManifest.pe64LibDir(arch: arch)
        let unix = EngineManifest.unixLibDir(arch: arch)
        let name = InstalledEngine.shimRealName
        let shim = root.appending(path: "d3dmetal-tsshim/wine")
        let real = root.appending(path: "d3dmetal/wine/\(pe)/d3d12.dll")
        try PEExportName.patched(Data(contentsOf: real), to: "\(name).dll")
            .write(to: shim.appending(path: "\(pe)/\(name).dll"))
        let unixDir = shim.appending(path: unix)
        try FileManager.default.createDirectory(at: unixDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: unixDir.appending(path: "\(name).so").path,
                                                  withDestinationPath: "../../../d3dmetal/wine/\(unix)/d3d12.so")
    }
}
