import Foundation
import Observation

/// The Settings import flow is independent of the catalog, CLI and per-environment
/// engine selector. Reading a manifest never installs its components.
@Observable @MainActor
public final class CustomEngineImport {
    private let defaults: UserDefaults
    private static let key = "allowCustomEngineImports"
    private var authorization = UUID()
    public private(set) var isEnabled: Bool

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.key)
    }

    public func enableAfterWarning() {
        defaults.set(true, forKey: Self.key)
        isEnabled = true
    }

    public func disable() {
        authorization = UUID()
        isEnabled = false
        defaults.removeObject(forKey: Self.key)
    }

    /// Keep the exact, validated manifest the user saw. Retrying an install must not
    /// fetch a new manifest from a URL that may now point to different components.
    public struct Review: Sendable {
        public let manifest: EngineManifest
        public let source: URL
        fileprivate let authorization: UUID
    }

    public func review(from source: URL, reservedIDs: Set<String>) async throws -> Review {
        guard isEnabled else { throw CancellationError() }
        let token = authorization
        let manifest = try await Self.load(from: source, reservedIDs: reservedIDs)
        try Task.checkCancellation()
        guard token == authorization, isEnabled else { throw CancellationError() }
        return Review(manifest: manifest, source: source, authorization: token)
    }

    public func install(_ review: Review, in store: EngineStore, reservedIDs: Set<String>,
                        progress: DownloadProgress? = nil) async throws -> InstalledEngine {
        guard isEnabled, review.authorization == authorization else { throw CancellationError() }
        try review.manifest.validateForCustomImport(reservedIDs: reservedIDs)
        let accepted = Set(try store.installedEngines().flatMap { $0.manifest.acceptedLicenses ?? [] })
        return try await store.install(review.manifest, accepted: accepted, existingEnginePolicy: .reject, progress: progress)
    }

    public nonisolated static func manifestURL(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    // A manifest is a small JSON document. Bound both paths so an archive or a server
    // without Content-Length cannot fill memory while the review sheet is open.
    private nonisolated static let limit = 1_048_576
    private nonisolated static let tooLarge = PeatError.failed("Choose an engine manifest JSON file up to 1 MB.")

    private nonisolated static func fetch(_ url: URL) async throws -> (Data, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (bytes, response) = try await session.bytes(for: request)
        guard response.expectedContentLength <= limit else { throw tooLarge }
        var body = Data()
        for try await byte in bytes {
            guard body.count < limit else { throw tooLarge }
            body.append(byte)
        }
        return (body, response)
    }

    @concurrent
    nonisolated static func load(from source: URL, reservedIDs: Set<String> = [],
                                 fetch: @Sendable (URL) async throws -> (Data, URLResponse) = fetch) async throws -> EngineManifest {
        try Task.checkCancellation()
        let data: Data
        if source.isFileURL {
            guard [nil, "", "localhost"].contains(source.host?.lowercased()),
                  try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw PeatError.failed("Choose an engine manifest JSON file.")
            }
            let file = try FileHandle(forReadingFrom: source)
            defer { try? file.close() }
            data = try file.read(upToCount: limit + 1) ?? Data()
        } else {
            guard manifestURL(from: source.absoluteString) != nil else {
                throw PeatError.failed("Enter a valid HTTP or HTTPS URL for the engine manifest JSON.")
            }
            let (body, response) = try await fetch(source)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let final = http.url, manifestURL(from: final.absoluteString) != nil,
                  source.scheme?.lowercased() != "https" || final.scheme?.lowercased() == "https" else {
                throw PeatError.failed("The engine manifest URL did not return a successful response. Check the URL and try again.")
            }
            data = body
        }
        try Task.checkCancellation()
        guard data.count <= limit else { throw tooLarge }
        let manifest: EngineManifest
        do { manifest = try JSONDecoder.peat.decode(EngineManifest.self, from: data) }
        catch is DecodingError {
            throw PeatError.failed("This JSON is not a valid engine manifest. Use Peat's engine manifest format.")
        }
        try manifest.validateForCustomImport(reservedIDs: reservedIDs)
        if !source.isFileURL, manifest.components.values.contains(where: { $0.url.isFileURL }) {
            throw PeatError.failed("A manifest from the web cannot use local files. Choose a local manifest instead.")
        }
        return manifest
    }
}

extension EngineManifest {
    func validateForCustomImport(reservedIDs: Set<String> = []) throws {
        try validate()
        guard !reservedIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw PeatError.failed("This engine ID is reserved by Peat. Give each custom build a unique ID.")
        }
        guard components.values.allSatisfy({ $0.url.user == nil && $0.url.password == nil }) else {
            throw PeatError.failed("Component URLs cannot include a username or password.")
        }
    }
}
