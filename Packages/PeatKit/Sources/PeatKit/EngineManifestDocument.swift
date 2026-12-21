import Foundation

/// One portable document can distribute Wine builds, shared renderers or
/// both. The entries stay independently installable and versioned.
public struct EngineManifestDocument: Codable, Sendable {
    public let engines: [EngineManifest]
    public let renderers: [RendererManifest]
    public let isLegacyEngine: Bool

    public init(engines: [EngineManifest] = [], renderers: [RendererManifest] = []) {
        self.engines = engines
        self.renderers = renderers
        isLegacyEngine = false
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, engines, renderers, id, components }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if !fields.contains(.schemaVersion), !fields.contains(.engines), !fields.contains(.renderers) {
            // Original Highball and Peat engine documents go through the same review.
            engines = [try EngineManifest(from: decoder)]
            renderers = []
            isLegacyEngine = true
            return
        }
        guard try fields.decode(Int.self, forKey: .schemaVersion) == 1,
              !fields.contains(.id), !fields.contains(.components) else {
            throw PeatError.failed("Use engine manifest version 1 with engines, renderers or both.")
        }
        engines = fields.contains(.engines) ? try fields.decode([EngineManifest].self, forKey: .engines) : []
        renderers = fields.contains(.renderers) ? try fields.decode([RendererManifest].self, forKey: .renderers) : []
        isLegacyEngine = false
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(1, forKey: .schemaVersion)
        if !engines.isEmpty { try fields.encode(engines, forKey: .engines) }
        if !renderers.isEmpty { try fields.encode(renderers, forKey: .renderers) }
    }

    public enum Item: Identifiable, Sendable {
        case engine(EngineManifest)
        case renderer(RendererManifest)

        public var id: String {
            switch self {
            case .engine(let value): value.id
            case .renderer(let value): value.id
            }
        }

        public var displayName: String {
            switch self {
            case .engine(let value): value.displayName
            case .renderer(let value): value.displayName
            }
        }

        public var components: [String: EngineManifest.Component] {
            switch self {
            case .engine(let value): value.components
            case .renderer(let value): value.components
            }
        }
    }

    public var items: [Item] { engines.map(Item.engine) + renderers.map(Item.renderer) }

    public func validate() throws {
        var ids = Set<String>()
        guard !engines.isEmpty || !renderers.isEmpty else {
            throw PeatError.failed("Add at least one engine or renderer to the engine manifest.")
        }
        for item in items {
            guard ids.insert(item.id.lowercased()).inserted else {
                throw PeatError.failed("Give every engine and renderer in this manifest a unique ID.")
            }
            switch item {
            case .engine(let engine): try engine.validateForCustomImport()
            case .renderer(let renderer): try renderer.validate()
            }
        }
    }

    public static func read(from source: URL) async throws -> Self {
        try await CustomEngineImport.load(from: source)
    }
}

/// Both the app and CLI preflight the complete selection before any download.
/// A release already on disk is never replaced by a custom import.
public struct EngineManifestInstaller: Sendable {
    public let paths: PeatPaths

    public init(paths: PeatPaths = PeatPaths()) { self.paths = paths }

    public enum Unavailable: Sendable {
        case installed, reserved, macOS
    }

    public func unavailable(in manifest: EngineManifestDocument) throws -> [String: Unavailable] {
        let engines = try EngineStore(paths: paths).installedEngines(repair: false)
        let rendererStore = RendererStore(paths: paths)
        let installedEngines = Set(engines.map { $0.id.lowercased() })
        let installedRenderers = Set(try rendererStore.availablePackages().filter(rendererStore.installed).map { $0.id.lowercased() })
        let reservedEngines = Set(try BundledData.shared.engines.map { $0.id.lowercased() })
            .union(try BottleStore(paths: paths).list(persistUpdates: false).map { $0.settings.engineID.lowercased() })
        let reservedRenderers = Set(try rendererStore.reservedIDs().map { $0.lowercased() })
        var reasons: [String: Unavailable] = [:]
        for engine in manifest.engines {
            let id = engine.id.lowercased()
            if installedEngines.contains(id) { reasons[engine.id] = .installed }
            else if reservedEngines.contains(id) { reasons[engine.id] = .reserved }
            else if !engine.runs(onMacOS: EngineManifest.currentMacOS) { reasons[engine.id] = .macOS }
        }
        for renderer in manifest.renderers {
            let id = renderer.id.lowercased()
            if installedRenderers.contains(id) { reasons[renderer.id] = .installed }
            else if reservedRenderers.contains(id) { reasons[renderer.id] = .reserved }
        }
        return reasons
    }

    public func install(_ manifest: EngineManifestDocument, selecting ids: Set<String>,
                        acceptedLicenses: Set<String> = [], progress: DownloadProgress? = nil) async throws {
        try manifest.validate()
        guard !ids.isEmpty, ids.isSubset(of: manifest.items.map(\.id)) else {
            throw PeatError.failed("Choose one or more entries from this engine manifest.")
        }
        let blocked = try unavailable(in: manifest)
        if let id = ids.sorted().first(where: { blocked[$0] != nil }) {
            throw PeatError.invalid("Cannot import \(id). Check the macOS requirement and choose a unique ID.")
        }
        let engines = EngineStore(paths: paths)
        let renderers = RendererStore(paths: paths)
        let accepted = acceptedLicenses.union(try engines.installedEngines(repair: false).flatMap { $0.manifest.acceptedLicenses ?? [] })
        for item in manifest.items where ids.contains(item.id) {
            try Task.checkCancellation()
            let report: DownloadProgress = { role, received, total in
                progress?("\(item.id) · \(role)", received, total)
            }
            switch item {
            case .engine(let engine):
                _ = try await engines.install(engine, accepted: accepted, existingEnginePolicy: .reject, progress: report)
            case .renderer(let renderer):
                try await renderers.install(renderer, progress: report)
            }
        }
    }
}
