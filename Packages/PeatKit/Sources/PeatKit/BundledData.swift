import Foundation
import PeatCatalog
import PeatCompatibility
import PeatResolver

/// The app, CLI and tests consume the same two immutable SwiftPM resource bundles.
/// Resolution happens once per process, in memory. A failed lookup never falls back
/// to an arbitrary working directory or a previous build.
public struct BundledData: Sendable {
    private static let result = Result { try BundledData() }

    public static var shared: Self { get throws { try result.get() } }
    public static var games: URL { get throws { try CompatibilityResources.games } }

    public let defaultEngine: EngineManifest
    public let engines: [EngineManifest]
    public let engineFamilies: [EngineFamily]
    public let engineLabels: [String: EngineLabel]
    public let rendererPackages: [RendererPackage]
    public let recipes: [String: Recipe]
    /// Keep old IDs for recipes, installed engines and exact version pins.
    /// One archive may have multiple catalog keys and supply several components.
    private let installedOnlyArchives: Set<String>

    public func isInstalledOnly(_ engine: EngineManifest) -> Bool {
        engine.components.values.contains { installedOnlyArchives.contains($0.sha256) }
    }

    public var downloadableEngines: [EngineManifest] {
        engines.filter { !isInstalledOnly($0) }
    }

    public var downloadableRenderers: [RendererPackage] {
        rendererPackages.filter { !$0.isInstalledOnly }
    }

    /// Keep the original descriptive fields when exporting a manifest or recipe.
    private let manifests: [String: Data]
    private let documents: [String: RecipeDocument]
    private let installerCatalog: Data

    public func manifestJSON(_ id: String? = nil) throws -> Data {
        let name = id ?? defaultEngine.id
        guard let data = manifests[name] else { throw PeatError.missing("engine profile '\(name)'") }
        return data
    }

    public func recipeJSON(_ id: String) throws -> Data {
        try document(id).resolved
    }

    public func document(_ id: String) throws -> RecipeDocument {
        guard let document = documents[id] else { throw PeatError.missing("recipe '\(id)'") }
        return document
    }

    /// Importing never changes the bundled index or the recipes used by Play.
    public func importRecipe(_ data: Data) throws -> RecipeDocument {
        guard let installers = try JSONSerialization.jsonObject(with: installerCatalog) as? Object else {
            throw PeatError.missing("catalog installer records")
        }
        let document = try RecipeDocument(data, profiles: Set(manifests.keys), installers: installers, importing: true)
        try document.checkReferences(in: recipes)
        return document
    }

    private init() throws {
        try self.init(metadata: CatalogResources.metadata, packages: CatalogResources.packages,
                      profiles: CatalogResources.profiles, recipes: CompatibilityResources.recipes)
    }

    init(metadata: URL, packages: URL, profiles: URL, recipes directory: URL) throws {
        struct Index: Decodable {
            let formatVersion: Int
            let defaultProfile: String
            let manifestSchema: String
            let engineFamilies: [EngineFamily]?
            let rendererPackages: [String: RendererPackage.Record]?
            let installedOnlyArchives: Set<String>?
        }
        let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: metadata))
        guard (1...2).contains(index.formatVersion) else {
            throw PeatError.invalid("Unsupported Peat catalog format \(index.formatVersion)")
        }
        var records = [String: Object]()
        for file in try Self.jsonFiles(in: packages) {
            records[file.deletingPathExtension().lastPathComponent] = try Self.read(file)
        }
        guard let installers = records.removeValue(forKey: "installers") else {
            throw PeatError.missing("catalog installer records")
        }
        installerCatalog = try Self.json(installers)
        let retired = index.installedOnlyArchives ?? []
        installedOnlyArchives = retired
        // The resolver takes the first available optional release. Keep 4.9 ahead of 4.10
        // for existing environments even though the version picker lists newer builds first.
        rendererPackages = try (index.rendererPackages ?? [:]).sorted {
            $0.key.compare($1.key, options: .numeric) == .orderedAscending
        }.map { id, record in
            try RendererPackage(id: id, record: record, packages: records, installedOnlyArchives: retired)
        }
        var engines = [EngineManifest]()
        var manifests = [String: Data]()
        for file in try Self.jsonFiles(in: profiles) {
            let id = file.deletingPathExtension().lastPathComponent
            var profile = try Self.read(file)
            guard profile["id"] as? String == id, profile["components"] == nil, profile["$schema"] == nil,
                  let refs = profile.removeValue(forKey: "packages") as? [String: String] else {
                throw PeatError.invalid("Malformed or mismatched profile \(file.lastPathComponent)")
            }
            var components = Object()
            for (slot, key) in refs {
                guard let component = records[slot]?[key] as? Object else {
                    throw PeatError.invalid("\(id) references missing package \(slot)/\(key)")
                }
                components[slot] = component
            }
            profile["$schema"] = index.manifestSchema
            profile["components"] = components
            let data = try Self.json(profile)
            let engine = try JSONDecoder.peat.decode(EngineManifest.self, from: data)
            try engine.validate()
            if engine.family == .wine {
                let resolver = engine.resolver(packages: rendererPackages)
                let standards = resolver.compatible.filter(\.standard).map(\.mode)
                guard Set(standards).count == standards.count, standards.contains(.dxmt),
                      standards.contains(.dxvk), standards.contains(.d3dmetal) else {
                    throw PeatError.invalid("Missing or duplicate standard graphics packages for \(id)")
                }
            }
            manifests[id] = data
            engines.append(engine)
        }
        guard let primary = engines.first(where: { $0.id == index.defaultProfile }) else {
            throw PeatError.invalid("Missing default profile \(index.defaultProfile)")
        }
        engineFamilies = index.engineFamilies ?? []
        var labels = [String: EngineLabel]()
        for engine in engines {
            if let family = engineFamilies.first(where: { $0.contains(engine.id) }) {
                labels[engine.id] = EngineLabel(engine, family: family)
            }
        }
        engineLabels = labels
        var offered = Set<String>()
        for family in engineFamilies {
            var architectures = Set<String>()
            for id in family.profiles {
                guard let engine = engines.first(where: { $0.id == id }),
                      !engine.components.values.contains(where: { retired.contains($0.sha256) }),
                      offered.insert(id).inserted, architectures.insert(engine.arch).inserted else {
                    throw PeatError.invalid("Missing or duplicate engine choice \(family.name) / \(id)")
                }
            }
        }
        guard engineFamilies.isEmpty || offered.contains(primary.id) else {
            throw PeatError.invalid("Default engine is missing from engine families")
        }
        self.defaultEngine = primary
        self.engines = [primary] + engines.filter { $0.id != primary.id }
        self.manifests = manifests

        var recipes = [String: Recipe]()
        var documents = [String: RecipeDocument]()
        let known = Set(manifests.keys)
        var seen = Set<String>()
        for kind in [Recipe.Kind.game, .launcher, .tweak] {
            let folder = directory.appending(path: kind.rawValue + "s")
            for file in try Self.jsonFiles(in: folder) {
                let id = file.deletingPathExtension().lastPathComponent
                guard seen.insert(id.lowercased()).inserted else {
                    throw PeatError.invalid("Duplicate recipe \(id)")
                }
                let document = try RecipeDocument(Data(contentsOf: file), profiles: known, installers: installers)
                let recipe = document.recipe
                guard recipe.id == id, recipe.kind == kind else {
                    throw PeatError.invalid("Recipe \(file.lastPathComponent) has the wrong ID or kind")
                }
                recipes[id] = recipe
                documents[id] = document
            }
        }
        for document in documents.values { try document.checkReferences(in: recipes) }
        self.recipes = recipes
        self.documents = documents
    }

    typealias Object = [String: Any]

    private static func jsonFiles(in directory: URL) throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { throw PeatError.missing("data in \(directory.lastPathComponent)") }
        return files
    }

    private static func read(_ url: URL) throws -> Object {
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object else {
            throw PeatError.invalid("Expected an object in \(url.lastPathComponent)")
        }
        return object
    }

    static func json(_ object: Object) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Only active routes select packages. A historical report may name a custom engine.
    static func resolve(_ recipe: Object, id: String, profiles: Set<String>, installers: Object) throws -> Object {
        func route(_ input: Object) throws -> Object {
            var output = input
            if let engine = input["engine"] as? String, !profiles.contains(engine) {
                throw PeatError.invalid("\(id) references missing profile \(engine)")
            }
            guard let steps = input["steps"] as? [Object] else { return input }
            output["steps"] = try steps.map { step -> Object in
                guard step["type"] as? String == "installer" else { return step }
                var resolved = step
                guard step["url"] == nil, step["sha256"] == nil,
                      let key = resolved.removeValue(forKey: "package") as? String,
                      let source = installers[key] as? Object else {
                    throw PeatError.invalid("\(id) requires a catalog installer without overrides")
                }
                guard let raw = source["url"] as? String, let url = URL(string: raw),
                      url.scheme == "https", !(url.host ?? "").isEmpty, url.user == nil, url.password == nil else {
                    throw PeatError.invalid("Invalid installer URL for \(key)")
                }
                if source["rolling"] as? Bool == true {
                    guard source["sha256"] is NSNull else {
                        throw PeatError.invalid("Rolling installer \(key) must have a null checksum")
                    }
                } else {
                    guard let hash = source["sha256"] as? String,
                          hash.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil else {
                        throw PeatError.invalid("Invalid installer checksum for \(key)")
                    }
                }
                resolved["url"] = raw
                resolved["sha256"] = source["sha256"]
                return resolved
            }
            return output
        }
        var result = try route(recipe)
        if let preview = recipe["previewRoute"] as? Object { result["previewRoute"] = try route(preview) }
        return result
    }
}
