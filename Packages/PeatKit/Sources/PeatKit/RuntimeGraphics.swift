import Foundation
import PeatResolver

extension RendererStore {
    public func hasAccepted(_ id: String) -> Bool {
        guard EngineManifest.gatedRenderers.values.contains(id) else { return false }
        return FileManager.default.fileExists(atPath: paths.renderers.appending(path: "licenses/\(id)").path)
    }

    public func accept(license id: String) throws {
        guard EngineManifest.gatedRenderers.values.contains(id) else { throw PeatError.invalid("Unknown renderer license") }
        let directory = paths.renderers.appending(path: "licenses")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(id.utf8).write(to: directory.appending(path: id), options: .atomic)
    }
}

extension InstalledEngine {
    var rendererStore: RendererStore {
        RendererStore(paths: PeatPaths(home: root.deletingLastPathComponent().deletingLastPathComponent()))
    }

    public func hasAccepted(_ id: String) -> Bool {
        (manifest.acceptedLicenses ?? []).contains(id)
            || (manifest.family != .highball && rendererStore.hasAccepted(id))
    }

    /// Pins belong to the environment. Nothing is written to the installed Wine manifest.
    public func selecting(_ pins: [String: String]) -> Self {
        var copy = self
        copy.rendererPins = pins
        return copy
    }

    public func selectedPackage(for mode: Renderer) -> RendererPackage? {
        guard manifest.family == .wine, let packages = try? BundledData.shared.rendererPackages else { return nil }
        let store = rendererStore
        let release = manifest.resolver(packages: packages).select(mode, pin: rendererPins[mode.rawValue]) { id in
            packages.first { $0.id == id }.map(store.installed) == true
        }
        return packages.first { $0.id == release?.id }
    }

    func sharedRendererDir(_ name: String) -> URL? {
        let mode: Renderer?
        switch name {
        case "d3dmetal-tsshim": mode = .d3dmetal
        case "d9vk", "d9vk-modern": mode = .dxvk
        default: mode = Renderer(rawValue: name)
        }
        guard let mode, let package = selectedPackage(for: mode) else { return nil }
        let dir = rendererStore.directory(package).appending(path: name, directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: dir.appending(path: "wine").path) ? dir : nil
    }

    public func canRun(_ mode: Renderer) -> Bool { mode.availability(in: self) == .available }

    public func suggestedRenderer(after current: Renderer) -> Renderer {
        let next = Renderer.suggestion(after: current, d3dmetalAvailable: canRun(.d3dmetal), vkd3dAvailable: canRun(.vkd3d))
        return canRun(next) ? next : Renderer.fallback(for: current, in: self)
    }

    public var graphicsModes: [Renderer] {
        [.dxmt, .mullion, .dxvk, .vkd3d, .d3dmetal, .winemetalgl, .wined3d].filter { $0.availability(in: self) != .notShipped }
    }

    public func graphicsName(_ mode: Renderer) -> String {
        if let package = selectedPackage(for: mode) { return package.displayName }
        if manifest.family == .metalSharp {
            switch mode {
            case .vkd3d: return "MetalVulkan (VKD3D-Proton + DXVK)"
            case .d3dmetal: return "D3DMetal 4"
            case .wined3d: return "WineD3D (WineMetalGL)"
            default: return Renderer.displayName(mode)
            }
        }
        return GamePageCopy.plainName(mode)
    }

    /// Keep the path token in existing recipe data working without an
    /// engine-local symlink to a shared package.
    func expandRendererPaths(_ value: String) -> String {
        guard value.contains("${renderers}") else { return value }
        if manifest.family == .highball {
            return value.replacingOccurrences(of: "${renderers}", with: renderersDir.path)
        }
        var result = value
        for role in ["d3dmetal-tsshim", "d3dmetal", "dxmt", "dxvk", "d9vk-modern", "d9vk", "vkd3d", "mullion", "winemetalgl"] {
            let placeholder = "${renderers}/\(role)/"
            if result.contains(placeholder), let dir = rendererDir(role) {
                result = result.replacingOccurrences(of: placeholder, with: dir.path + "/")
            }
        }
        return result
    }
}
