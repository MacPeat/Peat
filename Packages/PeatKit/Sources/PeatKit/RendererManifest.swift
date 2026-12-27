import Foundation

/// A standalone shared Wine overlay. Only the bundled catalog can make a
/// release standard. The manifest contains no executable install steps.
public struct RendererManifest: Codable, Identifiable, Sendable {
    public var id: String
    public var renderer: Renderer
    public var version: String
    public var arch: String
    public var wineSHA256: [String]
    public var components: [String: EngineManifest.Component]

    public var displayName: String {
        let name = renderer == .vkd3d ? "MetalVulkan" : Renderer.displayName(renderer)
        return "\(name) \(version)"
    }

    /// Check the document independently of the current Peat home. A renderer
    /// can be installed before any of the Wine builds it supports.
    public func validate() throws {
        guard renderer != .metalvr else {
            throw PeatError.invalid("MetalVR requires the OpenXR runtime and server bundled with MetalSharp Wine + FEX or MetalSharp Wine + Rosetta.")
        }
        guard EngineManifest.isManifestName(id), id.utf8.count <= 128,
              !["standard", "licenses", "imported"].contains(id.lowercased()) else {
            throw PeatError.failed("Choose a unique renderer ID using letters, numbers, periods, underscores or hyphens.")
        }
        guard version.range(of: #"\A[A-Za-z0-9][A-Za-z0-9 ._+()-]{0,79}\z"#, options: .regularExpression) != nil,
              arch == "x86_64" || arch == "arm64", renderer != .wined3d else {
            throw PeatError.failed("Check the renderer name, version and architecture. WineD3D comes with Wine.")
        }
        func isDigest(_ hash: String) -> Bool {
            hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard !wineSHA256.isEmpty, wineSHA256.allSatisfy(isDigest), Set(wineSHA256).count == wineSHA256.count else {
            throw PeatError.failed("List the full lowercase SHA-256 checksum of each compatible Wine archive once.")
        }
        try validateLayout()
        for (role, component) in components {
            guard component.kind == "renderer", !component.isOptional, component.refreshesPrefix != true,
                  component.acceptance == nil, isDigest(component.sha256),
                  component.size.map({ (1...1_099_511_627_776).contains($0) }) ?? true else {
                throw PeatError.invalid("Invalid renderer component or SHA-256 checksum for \(role)")
            }
            let url = component.url
            guard EngineManifest.isComponentURL(url), url.isFileURL || url.scheme?.lowercased() == "https",
                  url.user == nil, url.password == nil, !["", "/", ".", ".."].contains(url.lastPathComponent),
                  !url.lastPathComponent.contains("/") else {
                throw PeatError.failed("Use HTTPS or an absolute local file URL for each renderer archive. Leave out usernames and passwords.")
            }
            guard let extract = component.extract, extract.strip == nil || extract.subpath == nil,
                  [extract.strip, extract.subpath].compactMap({ $0 }).allSatisfy(EngineManifest.isManifestPath) else {
                throw PeatError.invalid("Invalid archive path for \(role)")
            }
        }
    }

    /// Roles are a closed set of non-overlapping destinations. Both a complete
    /// renderer directory and its wine/ subtree are useful distribution layouts.
    private func validateLayout() throws {
        let role = renderer.rawValue
        let metalVulkan = [
            "metalvulkan-wine": "sources/module", "metalvulkan-dxvk64": "sources/dxvk64",
            "metalvulkan-dxvk32": "sources/dxvk32", "metalvulkan-vkd3d": "sources/vkd3d",
            "metalvulkan-driver": "renderers/vkd3d/wine/x86_64-unix/metalvulkan"
        ]
        if renderer == .vkd3d, components["metalvulkan-wine"] != nil {
            guard arch == "x86_64", components.count == metalVulkan.count,
                  metalVulkan.allSatisfy({ components[$0.key]?.extract?.into == $0.value }) else {
                throw PeatError.failed("Use the complete MetalVulkan component set or a single vkd3d overlay.")
            }
            return
        }
        var allowed: Set<String> = [role]
        if renderer == .dxvk { allowed.formUnion(["d9vk", "d9vk-modern"]) }
        if renderer == .d3dmetal {
            allowed.insert("d3dmetal-tsshim")
            guard let metal = components[role], metal.extract?.into == "renderers/d3dmetal",
                  components["d3dmetal-tsshim"]?.extract?.into == "renderers/d3dmetal-tsshim/wine" else {
                throw PeatError.failed("D3DMetal requires the renderer and its matching timestamp shim.")
            }
            // Only the pinned legacy releases predate the signed redist/lib layout.
            if metal.extract?.subpath != "redist/lib" {
                guard try BundledData.shared.rendererPackages.contains(where: {
                    $0.mode == .d3dmetal && $0.components[role]?.sha256 == metal.sha256
                        && $0.components[role]?.extract?.subpath == metal.extract?.subpath
                }) else {
                    throw PeatError.failed("Use Apple’s signed redist/lib archive layout for a new D3DMetal release.")
                }
            }
        }
        guard components[role] != nil, components.allSatisfy({ name, source in
            guard allowed.contains(name), let into = source.extract?.into else { return false }
            return into == "renderers/\(name)" || into == "renderers/\(name)/wine"
        }) else {
            throw PeatError.invalid("Expected a \(role) overlay with matching renderer component names and destinations")
        }
    }

    public func validateForCustomImport(reservedIDs: Set<String>) throws {
        try validate()
        guard !reservedIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw PeatError.failed("This renderer ID is already in use. Give each custom build a unique ID.")
        }
    }
}
