import PeatRuntimes

/// A renderer release declares the Wine builds it supports. It can be
/// downloaded without Wine, and the same release can serve many environments.
public struct RendererRelease: Identifiable, Sendable {
    public let id: String
    public let mode: GraphicsMode
    public let version: String
    public let architecture: String
    public let wineChecksums: Set<String>
    public let standard: Bool
    /// An imported release can only run after an explicit selection.
    public let requiresPin: Bool
    /// A retired release can keep an existing environment working until it upgrades.
    public let installedOnly: Bool

    public init(id: String, mode: GraphicsMode, version: String, architecture: String,
                wineChecksums: Set<String>, standard: Bool, requiresPin: Bool = false, installedOnly: Bool = false) {
        self.id = id
        self.mode = mode
        self.version = version
        self.architecture = architecture
        self.wineChecksums = wineChecksums
        self.standard = standard
        self.requiresPin = requiresPin
        self.installedOnly = installedOnly
    }
}

/// A resolver is scoped to one runtime. It has no filesystem or download
/// dependencies. A package pin is exact and never falls through to another
/// version. Only a single matching standard is allowed for each mode.
public struct RendererResolver: Sendable {
    public let runtime: RuntimeAdapter
    public let compatible: [RendererRelease]

    public init(runtime: RuntimeAdapter, wineChecksum: String?, releases: [RendererRelease]) {
        self.runtime = runtime
        compatible = releases.filter { release in
            runtime.source(for: release.mode) == .shared
                && release.architecture == runtime.architecture
                && wineChecksum.map(release.wineChecksums.contains) == true
        }
    }

    public func select(_ mode: GraphicsMode, pin: String? = nil,
                       installed: (String) -> Bool) -> RendererRelease? {
        let options = compatible.filter { $0.mode == mode }
        if let pin { return options.first { $0.id == pin && installed($0.id) } }
        let automatic = options.filter { !$0.requiresPin }
        if let standard = automatic.first(where: { $0.standard }) {
            if installed(standard.id) { return standard }
            // A new recommendation must not interrupt an existing installation.
            // Never guess between multiple older versions or select an import.
            let existing = automatic.filter { !$0.standard && installed($0.id) }
            return existing.count == 1 ? existing.first : existing.first(where: \.installedOnly)
        }
        // Optional backends such as MetalVulkan become available after download.
        return automatic.first { installed($0.id) }
    }
}
