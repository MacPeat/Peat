import Foundation

/// An entry in the catalog's chooser. Historical profiles remain addressable by ID
/// for restores and recipes. Only the listed profiles can become new choices.
public struct EngineFamily: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let profiles: [String]
    let legacyLines: [String]?
    let builtInGraphics: [String: String]

    func contains(_ id: String) -> Bool {
        if profiles.contains(id) { return true }
        guard let line = EngineManifest.line(of: id) else { return false }
        return legacyLines?.contains(line) == true || profiles.contains { EngineManifest.line(of: $0) == line }
    }
}

public struct EngineMenu: Sendable {
    public struct Group: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let version: String?
        public let variants: [EngineChoice]

        /// Keep the architecture when switching. For creation use catalog order.
        public func preferred(arch: String?) -> EngineChoice? {
            variants.first { $0.arch == arch } ?? variants.first
        }
    }

    public let groups: [Group]
    /// The actual assignment, including an older or missing build. Looking at the
    /// menu must never upgrade an environment or silently change its architecture.
    public let current: EngineChoice?
    public let defaultID: String
    private let families: [EngineFamily]

    public init(catalog: BundledData, visible: [EngineManifest], installed: [InstalledEngine],
                currentID: String? = nil, macOS: String = EngineManifest.currentMacOS) {
        families = catalog.engineFamilies
        defaultID = catalog.defaultEngine.id
        let offered = Set(catalog.engineFamilies.flatMap(\.profiles))
        var known = visible.filter { offered.contains($0.id) }
        if let currentID, !known.contains(where: { $0.id == currentID }),
           let assigned = catalog.engines.first(where: { $0.id == currentID }) {
            known.append(assigned)
        }
        let inventory = EngineStore.engineChoices(installed: installed, known: known,
            bundledIDs: Set(catalog.engines.map(\.id)), currentID: currentID, allRevisions: true, macOS: macOS)
        current = inventory.first { $0.id == currentID }
        let available = Dictionary(uniqueKeysWithValues: inventory.filter(\.selectable).map { ($0.id, $0) })
        let visibleIDs = Set(visible.map(\.id))
        let choices = catalog.engineFamilies.compactMap { family -> Group? in
            let variants = family.profiles.filter(visibleIDs.contains).compactMap { available[$0] }
            guard !variants.isEmpty else { return nil }
            return Group(id: family.id, name: family.name, version: family.version, variants: variants)
        }
        // User imports are explicit choices. Never infer a product from a custom ID.
        groups = choices + inventory.filter { $0.custom && $0.selectable }.map {
            Group(id: "custom:\($0.id)", name: $0.displayName, version: nil, variants: [$0])
        }
    }

    public func group(for id: String) -> Group? {
        groups.first { $0.variants.contains { $0.id == id } }
    }

    /// The newest advertised counterpart of an old default is a candidate for
    /// new environments. The assigned build remains available separately above.
    public func choice(for id: String?) -> EngineChoice? {
        guard let id else { return nil }
        if let exact = group(for: id) { return exact.variants.first { $0.id == id } }
        guard let family = families.first(where: { $0.contains(id) }),
              let group = groups.first(where: { $0.id == family.id }) else { return nil }
        return group.preferred(arch: current?.arch)
    }

    public var currentName: String? {
        guard let current else { return nil }
        if current.custom { return current.displayName }
        return families.first { $0.contains(current.id) }?.name ?? current.displayName
    }
}
