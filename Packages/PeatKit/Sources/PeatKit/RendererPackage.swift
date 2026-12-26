import Foundation
import PeatResolver
import PeatRuntimes

public struct RendererPackage: Identifiable, Sendable {
    struct Record: Decodable {
        let renderer: Renderer
        let version: String
        let arch: String
        let wine: [String]
        let standard: Bool
        let packages: [String: String]
        let recipePackages: [String: String]?
    }

    let release: RendererRelease
    let components: [String: EngineManifest.Component]
    /// Only a built-in opt-in recipe may request these. They are never part
    /// of a renderer install, exported manifest or Wine's DLL search path.
    let recipeComponents: [String: EngineManifest.Component]

    public var id: String { release.id }
    public var mode: Renderer { release.mode }
    public var version: String { release.version }
    public var isStandard: Bool { release.standard }
    public var isInstalledOnly: Bool { release.installedOnly }
    public var isCustom: Bool { release.requiresPin }
    public var displayName: String { manifest.displayName }

    /// Portable form of a catalog entry, with all component and Wine references resolved.
    public var manifest: RendererManifest {
        RendererManifest(id: id, renderer: mode, version: release.version,
                         arch: release.architecture, wineSHA256: release.wineChecksums.sorted(),
                         components: components)
    }

    init(importing manifest: RendererManifest) {
        release = RendererRelease(id: manifest.id, mode: manifest.renderer, version: manifest.version,
                                  architecture: manifest.arch, wineChecksums: Set(manifest.wineSHA256),
                                  standard: false, requiresPin: true)
        components = manifest.components
        recipeComponents = [:]
    }
    public var downloadBytes: Int {
        var seen = Set<URL>()
        return components.values.reduce(0) { $0 + (seen.insert($1.url).inserted ? ($1.size ?? 0) : 0) }
    }

    /// Settings groups rollback packages with their standard release. Two
    /// standard builds for different Wine binaries remain separate downloads.
    public static func downloadGroups(_ packages: [Self]) -> [[Self]] {
        var groups = packages.filter(\.isStandard).map { [$0] }
        for package in packages.filter({ !$0.isStandard }).sorted(by: versionOrder) {
            if let index = groups.firstIndex(where: { group in
                let base = group[0]
                return base.isStandard && base.mode == package.mode
                    && base.release.architecture == package.release.architecture
                    && package.release.wineChecksums.isSubset(of: base.release.wineChecksums)
            }) {
                groups[index].append(package)
            } else {
                groups.append([package])
            }
        }
        return groups
    }

    static func versionOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.isCustom != rhs.isCustom { return !lhs.isCustom }
        if lhs.isStandard != rhs.isStandard { return lhs.isStandard }
        return lhs.id.compare(rhs.id, options: .numeric) == .orderedDescending
    }

    init(id: String, record: Record, packages: [String: BundledData.Object], installedOnlyArchives: Set<String>) throws {
        guard EngineManifest.isManifestName(id), !record.packages.isEmpty, !record.wine.isEmpty else {
            throw PeatError.invalid("Invalid renderer package \(id)")
        }
        let wine = try record.wine.map { key -> String in
            guard let source = packages["wine"]?[key] as? BundledData.Object,
                  let hash = source["sha256"] as? String else {
                throw PeatError.invalid("\(id) references missing Wine package \(key)")
            }
            return hash
        }
        func component(_ role: String, _ key: String) throws -> EngineManifest.Component {
            guard EngineManifest.isManifestName(role), let object = packages[role]?[key] as? BundledData.Object else {
                throw PeatError.invalid("\(id) references missing renderer component \(role)/\(key)")
            }
            let source = try JSONDecoder.peat.decode(EngineManifest.Component.self, from: BundledData.json(object))
            guard source.kind == "renderer", source.url.scheme == "https", EngineManifest.isComponentURL(source.url),
                  source.sha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
                  let extract = source.extract, extract.into.hasPrefix("renderers/") || extract.into.hasPrefix("sources/"),
                  [extract.into, extract.strip, extract.subpath].compactMap({ $0 }).allSatisfy(EngineManifest.isManifestPath) else {
                throw PeatError.invalid("Invalid component \(role) in \(id)")
            }
            return source
        }
        var members: [String: EngineManifest.Component] = [:]
        for (role, key) in record.packages { members[role] = try component(role, key) }
        var extras: [String: EngineManifest.Component] = [:]
        for (role, key) in record.recipePackages ?? [:] {
            let source = try component(role, key)
            guard record.renderer == .dxvk, role == "d9vk-modern", members[role] == nil,
                  source.extract?.into == "renderers/\(role)/wine", !installedOnlyArchives.contains(source.sha256) else {
                throw PeatError.invalid("Invalid recipe component \(role) in \(id)")
            }
            extras[role] = source
        }
        recipeComponents = extras
        let retired = members.values.contains { installedOnlyArchives.contains($0.sha256) }
        guard !record.standard || !retired else {
            throw PeatError.invalid("Standard renderer \(id) requires a retired archive")
        }
        release = RendererRelease(id: id, mode: record.renderer, version: record.version,
                                  architecture: record.arch, wineChecksums: Set(wine), standard: record.standard,
                                  installedOnly: retired)
        components = members
    }
}

/// The version picker is scoped to the Wine build, independently of the
/// currently selected graphics mode. A game can choose a release in one step.
public struct RendererVersionGroup: Identifiable, Sendable {
    public let id: Renderer
    public let name: String
    public let versions: [RendererPackage]
    public let recommendedID: String?
    public let defaultInstalledID: String?
}

/// One group per renderer. Installed rollback builds stay visible below the
/// current release. Only versions still available to download go in its menu.
public struct RendererDownloadSection: Identifiable, Sendable {
    public enum Status: Sendable { case inUse, unused, available }

    public struct Row: Identifiable, Sendable {
        public let package: RendererPackage
        public let alternatives: [RendererPackage]
        public let isPreviousBuild: Bool
        public let status: Status
        public var id: String { package.id }
    }

    public let id: Renderer
    public let rows: [Row]

    public static func grouped(_ packages: [RendererPackage], installed: Set<String>, inUse: Set<String>) -> [Self] {
        let catalog = packages.filter { !$0.isCustom && (!$0.isInstalledOnly || installed.contains($0.id)) }
        let custom = packages.filter { $0.isCustom && installed.contains($0.id) }
        var sections: [Renderer: [Row]] = [:]
        var order: [Renderer] = []
        for versions in RendererPackage.downloadGroups(catalog) + custom.map({ [$0] }) {
            guard let primary = versions.first else { continue }
            if sections[primary.mode] == nil { order.append(primary.mode) }
            let alternatives = versions.dropFirst().filter { !installed.contains($0.id) }
            for package in versions where package.id == primary.id || installed.contains(package.id) {
                let status: Status = installed.contains(package.id) ? (inUse.contains(package.id) ? .inUse : .unused) : .available
                let row = Row(package: package, alternatives: package.id == primary.id ? alternatives : [],
                              isPreviousBuild: package.id != primary.id || package.isInstalledOnly, status: status)
                sections[package.mode, default: []].append(row)
            }
        }
        return order.map { Self(id: $0, rows: sections[$0, default: []]) }
    }
}

extension EngineManifest {
    public func rendererVersionGroups(in packages: [RendererPackage], installed: Set<String>) -> [RendererVersionGroup] {
        let resolver = resolver(packages: packages)
        let ids = Set(resolver.compatible.map(\.id))
        let groups = Dictionary(grouping: packages.filter { ids.contains($0.id) }, by: \.mode)
        return InstalledEngine.backendOrder.compactMap { mode in
            guard let versions = groups[mode] else { return nil }
            return RendererVersionGroup(id: mode, name: rendererTypeName(mode),
                                        versions: versions.sorted(by: RendererPackage.versionOrder),
                                        recommendedID: resolver.select(mode, installed: { _ in true })?.id,
                                        defaultInstalledID: resolver.select(mode, installed: installed.contains)?.id)
        }
    }

    func resolver(packages: [RendererPackage]) -> RendererResolver {
        RendererResolver(runtime: adapter, wineChecksum: components["wine"]?.sha256,
                         releases: packages.map(\.release))
    }

    public func compatibleRenderers(in packages: [RendererPackage]) -> [RendererPackage] {
        let ids = Set(resolver(packages: packages).compatible.map(\.id))
        return packages.filter { ids.contains($0.id) }
    }

    /// Switch review and setup use the same set. A compatible user choice
    /// replaces the standard package for its mode.
    public func setupRenderers(in packages: [RendererPackage], pins: [String: String]) -> [RendererPackage] {
        guard family == .wine else { return [] }
        let compatible = compatibleRenderers(in: packages)
        let selected = compatible.filter { pins[$0.mode.rawValue] == $0.id }
        let pinned = Set(selected.map(\.mode))
        return selected + compatible.filter { $0.isStandard && !pinned.contains($0.mode) }
    }

    public func rendererVersions(for mode: Renderer, in packages: [RendererPackage] = (try? BundledData.shared.downloadableRenderers) ?? []) -> [RendererPackage] {
        return compatibleRenderers(in: packages).filter { $0.mode == mode }.sorted(by: RendererPackage.versionOrder)
    }
}
