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

    public init(id: String, mode: GraphicsMode, version: String, architecture: String,
                wineChecksums: Set<String>, standard: Bool) {
        self.id = id
        self.mode = mode
        self.version = version
        self.architecture = architecture
        self.wineChecksums = wineChecksums
        self.standard = standard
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
        if let standard = options.first(where: { $0.standard }) {
            return installed(standard.id) ? standard : nil
        }
        // Optional backends such as MetalVulkan become available after download.
        return options.first { installed($0.id) }
    }
}
