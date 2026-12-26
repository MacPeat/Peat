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

    /// Record the versions actually used, including helpers such as DXMT for
    /// 32-bit D3DMetal games. Exact overrides remain separate so a game's
    /// Recommended choice can bypass them. No downloads or license changes.
    func automaticRendererPackages() -> [String: String]? {
        guard manifest.family == .wine, let packages = try? BundledData.shared.rendererPackages else { return nil }
        let resolver = manifest.resolver(packages: packages)
        let installed = Set(packages.filter(rendererStore.installed).map(\.id))
        var result: [String: String] = [:]
        for mode in Self.backendOrder {
            result[mode.rawValue] = resolver.select(mode, installed: installed.contains)?.id
        }
        return result
    }

    /// A new standard can be offered even after another environment downloaded
    /// it. Ignore unused backends and deliberate renderer or engine pins.
    public func proposedRendererUpdates(for settings: BottleSettings, in packages: [RendererPackage],
                                        installed: Set<String>) -> [RendererPackage] {
        guard manifest.family == .wine, settings.engineID == id, !settings.engineVersionPinned else { return [] }
        let compatible = manifest.compatibleRenderers(in: packages)
        let resolver = manifest.resolver(packages: compatible)
        return compatible.filter { package in
            let key = package.mode.rawValue
            guard package.isStandard, !package.isInstalledOnly, settings.rendererPackages[key] == nil,
                  let previous = resolver.select(package.mode, pin: settings.resolvedRendererPackages?[key],
                                                 installed: installed.contains),
                  !previous.requiresPin, previous.id != package.id else { return false }
            return installed.contains(package.id) || !FileManager.default.fileExists(atPath: rendererStore.removalMarker(package).path)
        }
    }

    public func selectedPackage(for mode: Renderer, installedOnly: Bool = true) -> RendererPackage? {
        guard manifest.family == .wine, var packages = try? BundledData.shared.rendererPackages else { return nil }
        let store = rendererStore
        let pin = rendererPins[mode.rawValue]
        if let pin, let custom = store.importedPackage(pin, catalog: packages) {
            packages.append(custom)
        }
        let release = manifest.resolver(packages: packages).select(mode, pin: pin) { id in
            guard let package = packages.first(where: { $0.id == id }) else { return false }
            return (!installedOnly && !package.isInstalledOnly) || store.installed(package)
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

    static let backendOrder: [Renderer] = [.dxmt, .mullion, .metalvr, .dxvk, .vkd3d, .d3dmetal, .winemetalgl, .wined3d]

    /// Launch and repair decisions only consider backends that are present.
    public var graphicsModes: [Renderer] {
        Self.backendOrder.filter { $0.availability(in: self) != .notShipped }
    }

    /// The picker can also offer an explicit download. Use the same resolver and
    /// exact environment pin as launch, so an unavailable pin never silently changes.
    public var graphicsChoices: [GraphicsChoice] {
        manifest.graphicsChoices(in: rendererStore, installed: self)
    }

    public func graphicsName(_ mode: Renderer) -> String {
        if let package = selectedPackage(for: mode) ?? selectedPackage(for: mode, installedOnly: false) {
            return package.displayName
        }
        return manifest.graphicsName(mode)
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

public struct GraphicsChoice: Identifiable, Sendable {
    public var id: Renderer { mode }
    public let mode: Renderer
    public let name: String
    public let download: RendererPackage?
    public let needsLicense: Bool
    /// A Wine build may have only a custom overlay for this mode. Choosing
    /// that row must record the exact build rather than enable it globally.
    public var requiredPin: String? = nil
}

extension EngineManifest {
    /// Short names for the renderer selector and its version headings.
    public func rendererTypeName(_ mode: Renderer) -> String {
        if mode == .vkd3d { return family == .highball ? "VKD3D-Proton" : "MetalVulkan" }
        return Renderer.displayName(mode)
    }

    /// Before Wine has been installed, only the catalog and the shared store
    /// are available. For existing environments, also respect exact pins and
    /// check the files in older Highball engines.
    public func graphicsChoices(in store: RendererStore, installed engine: InstalledEngine? = nil,
                                pins: [String: String]? = nil) -> [GraphicsChoice] {
        let catalog = try? BundledData.shared
        let builtIns = catalog?.engineFamilies.first { $0.profiles.contains(id) }?.builtInGraphics ?? [:]
        let packages = family == .wine ? ((try? store.availablePackages()) ?? catalog?.downloadableRenderers ?? []) : []
        let resolver = resolver(packages: packages)
        return InstalledEngine.backendOrder.compactMap { mode in
            guard let source = adapter.source(for: mode) else { return nil }
            // VR needs both halves of an installed runtime and an explicit headset session.
            if mode == .metalvr, engine?.metalVR == nil { return nil }
            let gate = Self.gatedRenderers[mode.rawValue]
            let needsLicense = gate.map { !(engine?.hasAccepted($0) ?? store.hasAccepted($0)) } ?? false
            if source == .shared {
                let pin = (pins ?? engine?.rendererPins)?[mode.rawValue]
                let release = resolver.select(mode, pin: pin, installed: { id in
                    packages.first { $0.id == id }.map(store.installed) == true
                }) ?? resolver.select(mode, pin: pin, installed: { _ in true })
                if release == nil, pin == nil,
                   let custom = resolver.compatible.first(where: { $0.mode == mode && $0.requiresPin }),
                   let package = packages.first(where: { $0.id == custom.id }) {
                    return GraphicsChoice(mode: mode, name: package.displayName, download: nil,
                                          needsLicense: needsLicense, requiredPin: package.id)
                }
                guard let package = packages.first(where: { $0.id == release?.id }) else { return nil }
                return GraphicsChoice(mode: mode, name: package.displayName,
                                      download: store.installed(package) ? nil : package, needsLicense: needsLicense)
            }
            if source == .engineLocal {
                let ships = builtIns[mode.rawValue] != nil || (family == .highball && components[mode.rawValue] != nil)
                guard engine?.ships(mode.rawValue) ?? ships else { return nil }
            }
            return GraphicsChoice(mode: mode, name: graphicsName(mode), download: nil, needsLicense: needsLicense)
        }
    }

    /// A signed MetalSharp application has its own versions, even for modes
    /// that also exist as independent packages. Only use its exact profile.
    public func graphicsName(_ mode: Renderer) -> String {
        let fallback = Renderer.displayName(mode)
        guard let catalog = try? BundledData.shared else { return fallback }
        if let label = catalog.engineFamilies.first(where: { $0.profiles.contains(id) })?.builtInGraphics[mode.rawValue] {
            return label
        }
        guard family == .highball else { return fallback }
        // Highball may override just one member of the support template.
        // Match the actual archive before falling back to the template version.
        if let source = components[mode.rawValue] {
            if let match = catalog.rendererPackages.first(where: {
                $0.mode == mode && $0.components[mode.rawValue]?.sha256 == source.sha256
            }) { return match.displayName }
            if mode == .dxmt {
                let file = source.url.deletingPathExtension().deletingPathExtension().lastPathComponent
                if file == "dxmt-v0.80-builtin" { return "DXMT 0.80" }
                if file.hasPrefix("dxmt-highball-"), let build = file.split(separator: "-").last {
                    return "DXMT \(build)"
                }
            }
            if let version = source.version, !version.isEmpty { return "\(fallback) \(version)" }
            return fallback
        }
        if mode == .wined3d, let version = components["wine"]?.version?.split(separator: " ").first,
           version.lowercased().hasPrefix("wine-") {
            return "WineD3D \(version.dropFirst(5))"
        }
        if let template = components["runtime"]?.sha256,
           catalog.rendererPackages.contains(where: { $0.components["dxvk"]?.sha256 == template }) {
            // Highball Template 1.0.11, when no overlay above replaced this mode.
            switch mode {
            case .dxmt: return "DXMT 0.74"
            case .dxvk: return "DXVK 1.10.4-async (Kegworks)"
            case .d3dmetal: return "D3DMetal 3.0"
            default: break
            }
        }
        return fallback
    }
}
