import Foundation

/// SwiftPM owns the bundle layout. Consumers only need the JSON locations.
public enum CatalogResources {
    public static var metadata: URL {
        get throws { try resource("catalog.json") }
    }

    public static var packages: URL {
        get throws { try resource("packages") }
    }

    public static var profiles: URL {
        get throws { try resource("profiles") }
    }

    private static func resource(_ name: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name])
        }
        return url
    }
}
