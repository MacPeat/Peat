import Foundation

/// Shared, versioned Wine overlays live outside engines and prefixes.
/// The catalog and explicitly imported builds have separate directories.
public struct RendererStore: PackageStore {
    public let paths: PeatPaths

    public init(paths: PeatPaths = PeatPaths()) { self.paths = paths }

    var imports: URL { paths.renderers.appending(path: "imported", directoryHint: .isDirectory) }

    public func availablePackages() throws -> [RendererPackage] {
        let catalog = try BundledData.shared.rendererPackages
        let available = catalog.filter { !$0.isInstalledOnly || installed($0) }
        guard Self.isDirectory(imports) else { return available }
        let names = try FileManager.default.contentsOfDirectory(atPath: imports.path)
        return available + names.sorted().compactMap { importedPackage($0, catalog: catalog) }
    }

    /// Keep a missing build's ID reserved until the owner clears its pin.
    public func reservedIDs() throws -> Set<String> {
        var ids = Set(try BundledData.shared.rendererPackages.map(\.id))
        if Self.isDirectory(imports) {
            ids.formUnion(try FileManager.default.contentsOfDirectory(atPath: imports.path))
        }
        for bottle in try BottleStore(paths: paths).list(persistUpdates: false) {
            ids.formUnion(bottle.settings.rendererPackages.values)
        }
        ids.formUnion(LibraryStore(paths: paths).rendererPreferences().values.compactMap { $0.version?.packageID })
        return ids
    }

    /// Launch checks only the exact pin. Ignore incomplete or damaged imports
    /// without hiding catalog entries or unrelated installed packages.
    func importedPackage(_ id: String, catalog: [RendererPackage]) -> RendererPackage? {
        guard EngineManifest.isManifestName(id), id.utf8.count <= 128, Self.isDirectory(imports),
              !catalog.contains(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else { return nil }
        let folder = imports.appending(path: id, directoryHint: .isDirectory)
        let url = folder.appending(path: "manifest.json")
        guard Self.isDirectory(folder),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size <= CustomEngineImport.limit,
              let document = try? JSONDecoder.peat.decode(EngineManifestDocument.self, from: Data(contentsOf: url)),
              document.engines.isEmpty, document.renderers.count == 1, let manifest = document.renderers.first,
              manifest.id == id, (try? manifest.validate()) != nil else { return nil }
        let package = RendererPackage(importing: manifest)
        return installed(package) ? package : nil
    }

    static func isDirectory(_ url: URL) -> Bool {
        let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return info?.isDirectory == true && info?.isSymbolicLink != true
    }

    private static func hasOverlay(in root: URL, for package: RendererPackage) -> Bool {
        let renderer = root.appending(path: package.mode.rawValue)
        let wine = renderer.appending(path: "wine")
        let libraries = wine.appending(path: EngineManifest.pe64LibDir(arch: package.release.architecture))
        guard [root, renderer, wine, libraries].allSatisfy(isDirectory),
              let files = try? FileManager.default.contentsOfDirectory(at: libraries, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return false
        }
        return files.contains { $0.pathExtension.lowercased() == "dll" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    func directory(_ package: RendererPackage) -> URL {
        (package.isCustom ? imports : paths.renderers).appending(path: package.id, directoryHint: .isDirectory)
    }

    public func installed(_ package: RendererPackage) -> Bool {
        let root = directory(package)
        if package.isCustom { return Self.hasOverlay(in: root, for: package) }
        return FileManager.default.fileExists(atPath: root.appending(path: "\(package.mode.rawValue)/wine").path)
    }

    /// Environment setup is the consumer of the standard renderer packages.
    /// Downloading an engine alone never installs, changes or removes them.
    public func prepare(for manifest: EngineManifest, pins: [String: String] = [:],
                        progress: DownloadProgress? = nil) async throws {
        for package in try setupPackages(for: manifest, pins: pins) {
            try await install(package, progress: progress)
        }
    }

    /// Library review and ordinary setup must choose the same graphics packages.
    func setupPackages(for manifest: EngineManifest, pins: [String: String]) throws -> [RendererPackage] {
        guard manifest.family == .wine else { return [] }
        let compatible = manifest.compatibleRenderers(in: try availablePackages())
        // A pinned version replaces its standard download. An incompatible
        // environment pin is dropped on an explicit engine switch.
        let selected = compatible.filter { pins[$0.mode.rawValue] == $0.id }
        let pinned = Set(selected.map(\.mode))
        return selected + compatible.filter { $0.isStandard && !pinned.contains($0.mode) }
    }

    public func install(_ package: RendererPackage, progress: DownloadProgress? = nil) async throws {
        if installed(package) { return }
        guard !package.isInstalledOnly else {
            throw PeatError.missing("\(package.displayName) is no longer available for download. Choose the standard version.")
        }
        guard !package.isCustom else { throw PeatError.missing("Import the manifest for \(package.id) again.") }
        try await publish(package, progress: progress)
        if package.isStandard { unlink(removalMarker(package).path) }
    }

    /// Only this explicit entry point may add a new custom renderer. Never
    /// redownload one from mutable on-disk metadata during setup or launch.
    @discardableResult
    public func install(_ manifest: RendererManifest, progress: DownloadProgress? = nil) async throws -> RendererPackage {
        try manifest.validateForCustomImport(reservedIDs: reservedIDs())
        let package = RendererPackage(importing: manifest)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        guard Self.isDirectory(imports) else { throw PeatError.invalid("Expected a renderer imports directory") }
        try await publish(package, progress: progress)
        return package
    }

    private func publish(_ package: RendererPackage, progress: DownloadProgress?) async throws {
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
                        notices: gptk ? ["License.rtf", "Acknowledgements.rtf"] : [],
                        confineToSubtree: package.isCustom)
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
        if package.mode == .winemetalgl,
           fm.fileExists(atPath: root.appending(path: "winemetalgl/module").path) {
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
        if package.isCustom {
            guard Self.hasOverlay(in: root, for: package) else {
                throw PeatError.missing("Wine renderer DLLs for \(package.manifest.arch) in \(package.id)")
            }
            try package.manifest.validateForCustomImport(reservedIDs: reservedIDs())
            let data = try JSONEncoder.peat.encode(EngineManifestDocument(renderers: [package.manifest]))
            guard data.count <= CustomEngineImport.limit else { throw PeatError.invalid("Renderer manifest exceeds 1 MB") }
            try data.write(to: root.appending(path: "manifest.json"), options: .withoutOverwriting)
        }
        try Task.checkCancellation()
        // Publish the completed directory in one move. Never replace a live version.
        do { try fm.moveItem(at: root, to: directory(package)) }
        catch { if package.isCustom || !installed(package) { throw error } }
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
