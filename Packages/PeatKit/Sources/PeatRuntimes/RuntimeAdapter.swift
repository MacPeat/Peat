/// Old manifests omit the family and keep Highball's engine-local layout.
public enum RuntimeFamily: String, Codable, Sendable {
    case highball
    case wine
    case metalSharp
}

/// Stable names in bottle settings and game overrides. These identify graphics
/// modes. The runtime adapter decides how a particular mode is activated.
public enum GraphicsMode: String, Codable, CaseIterable, Sendable {
    case wined3d, dxmt, mullion, metalvr, d3dmetal, dxvk, vkd3d, winemetalgl

    public var servesDirect3D12: Bool {
        self == .d3dmetal || self == .vkd3d || self == .mullion || self == .metalvr
    }
}

public enum RendererSource: Equatable, Sendable {
    case wine
    case builtIn(backend: String)
    case shared
    case engineLocal
}

/// A pure description of a Wine distribution. The signed MetalSharp launcher
/// controls its own loader and graphics stack on both architectures.
public struct RuntimeAdapter: Sendable {
    public let family: RuntimeFamily
    public let architecture: String

    public init(family: RuntimeFamily, architecture: String) {
        self.family = family
        self.architecture = architecture
    }

    public var needsPeatLoader: Bool { family != .metalSharp && architecture == "arm64" }

    public var signedApplication: String? {
        guard family == .metalSharp else { return nil }
        return architecture == "arm64" ? "MetalSharp-Wine.app" : "MetalSharp-Wine-x86_64.app"
    }

    public var wineRoot: String {
        signedApplication.map { "engine/\($0)/Contents" } ?? "engine"
    }

    public var executables: String { family == .metalSharp ? "MacOS" : "bin" }

    public func source(for mode: GraphicsMode) -> RendererSource? {
        switch family {
        case .metalSharp:
            // MetalSharp calls its Mullion lane "dxmt" in GRAPHICS_BACKEND.
            switch mode {
            case .mullion, .metalvr: return .builtIn(backend: "dxmt")
            case .wined3d: return .builtIn(backend: "wine")
            case .dxvk, .vkd3d, .d3dmetal: return .builtIn(backend: mode.rawValue)
            case .dxmt, .winemetalgl: return nil
            }
        case .highball, .wine:
            switch mode {
            case .wined3d: return .wine
            case .metalvr: return nil
            case .mullion, .winemetalgl: return family == .wine ? .shared : nil
            default: return family == .highball ? .engineLocal : .shared
            }
        }
    }

    /// The order for a fresh environment and for an unavailable environment
    /// default. Explicit game choices always get a chance to report errors.
    public var fallbackOrder: [GraphicsMode] {
        family == .metalSharp ? [.mullion, .dxvk, .wined3d] : [.dxmt, .dxvk, .wined3d]
    }

    public static func backendMode(_ name: String) -> GraphicsMode? {
        switch name {
        case "dxmt": .mullion
        case "wine": .wined3d
        case "d3dmetal", "vkd3d", "dxvk": GraphicsMode(rawValue: name)
        default: nil
        }
    }
}
