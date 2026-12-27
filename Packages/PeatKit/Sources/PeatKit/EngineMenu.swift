import Foundation

/// Only the listed profiles appear in the main chooser. The version picker
/// can also offer earlier builds of each profile, including declared legacy lines.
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

    func isEarlier(_ id: String, than profile: String) -> Bool {
        guard !profiles.contains(id), let line = EngineManifest.line(of: id) else { return false }
        return EngineManifest.isAtOrAfter(current: profile, wanted: id) || legacyLines?.contains(line) == true
    }
}

/// Catalog names describe a Wine distribution. The translator belongs to an
/// individual build, including when a family offers both architectures.
public struct EngineLabel: Equatable, Sendable {
    public let name: String
    public let revision: String?
    public let version: String?

    init(_ name: String) {
        self.name = name
        revision = nil
        version = nil
    }

    init(_ manifest: EngineManifest, family: EngineFamily) {
        let translator = manifest.requiresRosetta ? "Rosetta" : "FEX"
        name = "\(family.name) + \(translator)"
        // The MoltenVK and KosmicKrisp lines reuse revision numbers.
        revision = EngineManifest.revision(of: manifest.id).map {
            manifest.components["kosmickrisp"] == nil ? "r\($0)" : "KosmicKrisp r\($0)"
        }
        version = family.profiles.contains(manifest.id) ? family.version : nil
    }

    public var short: String { [name, revision].compactMap { $0 }.joined(separator: " · ") }
    public var full: String { [name, version, revision].compactMap { $0 }.joined(separator: " · ") }
}

extension EngineManifest {
    /// Old installs keep their original manifest. Only catalog IDs receive a
    /// catalog label, so custom builds retain the name their author supplied.
    public var engineLabel: EngineLabel {
        (try? BundledData.shared.engineLabels[id]) ?? EngineLabel(displayName)
    }
}

extension BundledData {
    /// Also used by explicit CLI assignments, where a hidden profile may already be installed.
    public func isHistoricalEngine(_ id: String) -> Bool {
        engines.contains { $0.id == id } && engineFamilies.contains { family in
            family.profiles.contains { family.isEarlier(id, than: $0) }
        }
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
    public var options: [EngineChoice] { groups.flatMap(\.variants) }
    /// The actual assignment, including an older or missing build. Looking at the
    /// menu must never upgrade an environment or silently change its architecture.
    public let current: EngineChoice?
    public let defaultID: String
    private let families: [EngineFamily]
    private let builds: [String: [EngineChoice]]
    private let newerRevision: EngineChoice?

    public init(catalog: BundledData, visible: [EngineManifest], installed: [InstalledEngine],
                currentID: String? = nil, macOS: String = EngineManifest.currentMacOS) {
        families = catalog.engineFamilies
        defaultID = catalog.defaultEngine.id
        let installedIDs = Set(installed.map(\.id))
        var known = visible.filter { installedIDs.contains($0.id) || !catalog.isInstalledOnly($0) }
        let visibleIDs = Set(known.map(\.id))
        if let currentID, !known.contains(where: { $0.id == currentID }),
           let assigned = catalog.engines.first(where: { $0.id == currentID }) {
            known.append(assigned)
        }
        let inventory = EngineStore.engineChoices(installed: installed, known: known,
            bundledIDs: Set(catalog.engines.map(\.id)), labels: catalog.engineLabels,
            currentID: currentID, allRevisions: true, macOS: macOS)
        current = inventory.first { $0.id == currentID }
        let available = Dictionary(uniqueKeysWithValues: inventory.filter(\.selectable).map { ($0.id, $0) })
        var versions = [String: [EngineChoice]]()
        let choices = catalog.engineFamilies.compactMap { family -> Group? in
            let variants = family.profiles.filter(visibleIDs.contains).compactMap { available[$0] }
            guard !variants.isEmpty else { return nil }
            for variant in variants {
                let earlier = available.values.filter { build in
                    !build.custom && build.arch == variant.arch && visibleIDs.contains(build.id)
                        && family.isEarlier(build.id, than: variant.id)
                }.sorted { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
                versions[variant.id] = [variant] + earlier
            }
            return Group(id: family.id, name: family.name, version: family.version, variants: variants)
        }
        builds = versions
        // A family can group different CPU variants or legacy lines. Only
        // suggest a later revision of the assigned line, even when the new
        // files are already installed for another environment.
        let imported = Set(installed.filter { $0.manifest.importedFromSettings == true }.map(\.id))
        if let current, current.installed, !current.custom, current.supported, !imported.contains(current.id),
           let line = EngineManifest.line(of: current.id),
           let revision = EngineManifest.revision(of: current.id) {
            let candidates = Set(visible.filter { !catalog.isInstalledOnly($0) }.map(\.id)).subtracting(imported)
            newerRevision = versions.values.joined().filter {
                candidates.contains($0.id) && $0.arch == current.arch
                    && EngineManifest.line(of: $0.id) == line
                    && (EngineManifest.revision(of: $0.id) ?? 0) > revision
            }.max { $0.id.compare($1.id, options: .numeric) == .orderedAscending }
        } else {
            newerRevision = nil
        }
        // User imports are explicit choices. Never infer a product from a custom ID.
        groups = choices + inventory.filter { $0.custom && $0.selectable }.map {
            Group(id: "custom:\($0.id)", name: $0.displayName, version: nil, variants: [$0])
        }
    }

    public func proposedUpdate(for settings: BottleSettings) -> EngineChoice? {
        guard !settings.engineVersionPinned, current?.id == settings.engineID else { return nil }
        return newerRevision
    }

    public func group(for id: String) -> Group? {
        groups.first { $0.variants.contains { $0.id == id } }
    }

    /// Recommended first, then visible rollback builds for the same CPU.
    public func versions(for id: String) -> [EngineChoice] {
        if let options = builds[id] { return options }
        if let options = builds.values.first(where: { $0.contains { $0.id == id } }) { return options }
        if let custom = group(for: id)?.variants.first, custom.custom { return [custom] }
        return []
    }

    public func exactChoice(for id: String?) -> EngineChoice? {
        guard let id else { return nil }
        return versions(for: id).first { $0.id == id }
    }

    public func familyGroup(for id: String) -> Group? {
        versions(for: id).first.flatMap { group(for: $0.id) }
    }

    public func isHistorical(_ id: String) -> Bool {
        versions(for: id).first.map { $0.id != id } ?? false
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

    public var currentLabel: EngineLabel? { current?.label }
    public var currentName: String? { currentLabel?.name }
    public var versionLabel: String? { currentLabel?.short }
    public var buildLabel: String? { currentLabel?.full }
}
