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

extension EngineManifest {
    func resolver(packages: [RendererPackage]) -> RendererResolver {
        RendererResolver(runtime: adapter, wineChecksum: components["wine"]?.sha256,
                         releases: packages.map(\.release))
    }

    public func compatibleRenderers(in packages: [RendererPackage]) -> [RendererPackage] {
        let ids = Set(resolver(packages: packages).compatible.map(\.id))
        return packages.filter { ids.contains($0.id) }
    }

    public func rendererVersions(for mode: Renderer, in packages: [RendererPackage] = (try? BundledData.shared.downloadableRenderers) ?? []) -> [RendererPackage] {
        return compatibleRenderers(in: packages).filter { $0.mode == mode }.sorted(by: RendererPackage.versionOrder)
    }
}
