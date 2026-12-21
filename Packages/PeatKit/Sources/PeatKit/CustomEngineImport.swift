import Foundation
import Observation

/// One opt-in and one review for all entries. A previous engine-only
/// permission cannot authorize the wider runtime import capability.
@Observable @MainActor
public final class CustomEngineImport {
    private let defaults: UserDefaults
    private static let key = "allowEngineManifestImports"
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
        public let manifest: EngineManifestDocument
        public let source: URL
        public let unavailable: [String: EngineManifestInstaller.Unavailable]
        public var availableIDs: Set<String> { Set(manifest.items.map(\.id)).subtracting(unavailable.keys) }
        fileprivate let installer: EngineManifestInstaller
        fileprivate let authorization: UUID
    }

    public func review(from source: URL, in installer: EngineManifestInstaller) async throws -> Review {
        guard isEnabled else { throw CancellationError() }
        let token = authorization
        let manifest = try await Self.load(from: source)
        try Task.checkCancellation()
        guard token == authorization, isEnabled else { throw CancellationError() }
        return try Review(manifest: manifest, source: source, unavailable: installer.unavailable(in: manifest),
                          installer: installer, authorization: token)
    }

    public func install(_ review: Review, selecting ids: Set<String>,
                        progress: DownloadProgress? = nil) async throws {
        guard isEnabled, review.authorization == authorization else { throw CancellationError() }
        guard ids.isSubset(of: review.availableIDs) else {
            throw PeatError.failed("Choose only available entries from the reviewed manifest.")
        }
        try await review.installer.install(review.manifest, selecting: ids, progress: progress)
    }

    public nonisolated static func manifestURL(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    // A manifest is a small JSON document. Bound both paths so an archive or a server
    // without Content-Length cannot fill memory while the review sheet is open.
    nonisolated static let limit = 1_048_576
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
    nonisolated static func load(from source: URL,
                                 fetch: @Sendable (URL) async throws -> (Data, URLResponse) = fetch) async throws -> EngineManifestDocument {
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
        let manifest: EngineManifestDocument
        do { manifest = try JSONDecoder.peat.decode(EngineManifestDocument.self, from: data) }
        catch is DecodingError {
            throw PeatError.failed("This JSON is not a valid engine manifest. Choose a v1 document or a legacy Wine manifest.")
        }
        try manifest.validate()
        if !source.isFileURL {
            guard manifest.isLegacyEngine || source.scheme?.lowercased() == "https" else {
                throw PeatError.failed("Use HTTPS for a version 1 engine manifest URL.")
            }
            guard !manifest.items.contains(where: { $0.components.values.contains(where: { $0.url.isFileURL }) }) else {
                throw PeatError.failed("A manifest from the web cannot use local files. Choose a local manifest instead.")
            }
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
