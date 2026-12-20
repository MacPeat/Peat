import Foundation
import XCTest
@testable import PeatKit

final class CustomEngineManifestSourceTests: XCTestCase {

    func testURLInputAcceptsHTTPAndHTTPSWithoutRequiringAFileExtension() {
        XCTAssertEqual(CustomEngineImport.manifestURL(from: "  https://engines.example/manifest?build=42\n")?.absoluteString,
                       "https://engines.example/manifest?build=42")
        XCTAssertNotNil(CustomEngineImport.manifestURL(from: "http://localhost:8000/engine.json"))
        for text in ["", "engine.json", "/tmp/engine.json", "file:///tmp/engine.json", "ftp://engines.example/engine.json", "https://"] {
            XCTAssertNil(CustomEngineImport.manifestURL(from: text), text)
        }
    }

    func testRemoteJSONLoadsWithoutAPeatRepositoryRestriction() async throws {
        let manifest = try await CustomEngineImport.load(from: URL(string: "https://engines.example/engine.json?build=42")!, fetch: Self.response)
        XCTAssertEqual(manifest.id, "custom-url-engine-r1")
        XCTAssertEqual(manifest.components["wine"]?.url.absoluteString, "https://archives.example/wine.tar.gz")
    }

    func testLocalFileAndRemoteJSONUseTheSameLoaderAndValidation() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "peat-manifest-source-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.manifestJSON.write(to: file)
        let manifest = try await CustomEngineImport.load(from: file)
        XCTAssertEqual(manifest.id, "custom-url-engine-r1")
        do {
            _ = try await CustomEngineImport.load(from: file, reservedIDs: [manifest.id])
            XCTFail("a reserved ID must fail for files too")
        } catch { XCTAssertTrue(String(describing: error).contains("unique ID")) }
    }

    func testRemoteReservedIDIsRejectedBeforeEngineInstallation() async throws {
        do {
            _ = try await CustomEngineImport.load(from: URL(string: "https://engines.example/engine.json")!,
                                                  reservedIDs: ["custom-url-engine-r1"], fetch: Self.response)
            XCTFail("a reserved engine ID must fail")
        } catch { XCTAssertTrue(String(describing: error).contains("unique ID")) }
    }

    func testHTTPErrorIsRejectedEvenWhenTheBodyIsValidManifestJSON() async throws {
        do {
            _ = try await CustomEngineImport.load(from: URL(string: "https://engines.example/not-found.json")!, fetch: Self.response)
            XCTFail("a non-success HTTP status must fail")
        } catch { XCTAssertTrue(String(describing: error).contains("successful response")) }
    }

    func testAWebPageInsteadOfJSONHasAnActionableError() async throws {
        do {
            _ = try await CustomEngineImport.load(from: URL(string: "https://engines.example/page")!, fetch: Self.response)
            XCTFail("HTML must not be treated as an engine manifest")
        } catch { XCTAssertTrue(String(describing: error).contains("not a valid engine manifest")) }
    }

    func testCancellationIsPreservedForTheExistingStopFlow() async throws {
        do {
            _ = try await CustomEngineImport.load(from: URL(string: "https://engines.example/cancelled.json")!, fetch: Self.response)
            XCTFail("a cancelled download must fail")
        } catch { XCTAssertEqual((error as? URLError)?.code, .cancelled) }
    }

    func testUnsupportedSourceSchemeIsRejected() async throws {
        do {
            _ = try await CustomEngineImport.load(from: URL(string: "ftp://engines.example/engine.json")!, fetch: Self.response)
            XCTFail("only file, HTTP and HTTPS sources are supported")
        } catch { XCTAssertTrue(String(describing: error).contains("HTTP or HTTPS")) }
    }

    private static let manifestJSON = Data("""
        {"id":"custom-url-engine-r1","displayName":"Custom URL engine","arch":"x86_64","minMacOS":"14.0",
         "components":{"wine":{"kind":"engine","url":"https://archives.example/wine.tar.gz","extract":{"into":"engine"},
         "sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}
        """.utf8)

    private static func response(for url: URL) async throws -> (Data, URLResponse) {
        if url.path == "/cancelled.json" { throw URLError(.cancelled) }
        let final = url.path == "/downgrade" ? URL(string: "http://engines.example/manifest")! : url
        let status = url.path == "/not-found.json" ? 404 : 200
        let response = HTTPURLResponse(url: final, statusCode: status, httpVersion: nil, headerFields: nil)!
        switch url.path {
        case "/page": return (Data("<html>Not JSON</html>".utf8), response)
        case "/large": return (Data(count: 1_048_577), response)
        case "/local":
            let json = String(decoding: manifestJSON, as: UTF8.self)
                .replacingOccurrences(of: "https://archives.example", with: "file:///tmp")
            return (Data(json.utf8), response)
        default: return (manifestJSON, response)
        }
    }

    func testUnsafeSourcesAreRefusedBeforeReview() async throws {
        XCTAssertNil(CustomEngineImport.manifestURL(from: "https://user:password@engines.example/manifest"))
        for path in ["downgrade", "local", "large"] {
            do {
                _ = try await CustomEngineImport.load(from: URL(string: "https://engines.example/\(path)")!, fetch: Self.response)
                XCTFail("Accepted \(path)")
            } catch is PeatError {}
        }
    }
}
