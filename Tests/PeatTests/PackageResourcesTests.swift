import CryptoKit
import XCTest
@testable import PeatKit

final class PackageResourcesTests: XCTestCase {
    private typealias Object = [String: Any]
    private let installer: Object = ["type": "installer", "package": "setup", "args": ["/quiet"]]
    private let url = "https://example.test/installer.exe"
    private let checksum = String(repeating: "a", count: 64)

    func testSteamFontFixesResolveThroughTheBundledGameDatabase() throws {
        let catalog = try BundledData.shared
        let games = GameDB(directories: GameDB.defaultDirectories())
        for (appID, id) in [(1859910, "legend-of-mortal"), (3097560, "liars-bar")] {
            let game = try XCTUnwrap(games[appID])
            XCTAssertEqual(game.id, id)
            let recipe = try XCTUnwrap(catalog.recipes[game.id])
            XCTAssertEqual(recipe.requires, ["steam", "corefonts"])
            XCTAssertNil(recipe.engine)
            XCTAssertNil(recipe.renderer)
            XCTAssertNil(recipe.gameRenderer)
            for step in recipe.steps {
                guard case .note = step else { return XCTFail("Unexpected change in \(id)") }
            }
        }
        XCTAssertNotNil(catalog.recipes["corefonts"])
    }

    func testBannerlordOverlayFixIsLimitedToTheLauncherAndGame() throws {
        let games = GameDB(directories: GameDB.defaultDirectories())
        let game = try XCTUnwrap(games[261550])
        let recipe = try XCTUnwrap(BundledData.shared.recipes[game.id])
        XCTAssertEqual(recipe.id, "mount-blade-ii-bannerlord")
        var overrides: [String: Set<String>] = [:]
        for step in recipe.steps {
            switch step {
            case let .registry(key, name, type, data):
                XCTAssertEqual(type, "REG_SZ")
                XCTAssertEqual(data, "")
                overrides[key, default: []].insert(name)
            case .note: break
            default: XCTFail("Unexpected step in the Bannerlord overlay fix")
            }
        }
        let dlls: Set<String> = ["gameoverlayrenderer", "gameoverlayrenderer64"]
        XCTAssertEqual(overrides, [
            #"HKCU\Software\Wine\AppDefaults\TaleWorlds.MountAndBlade.Launcher.exe\DllOverrides"#: dlls,
            #"HKCU\Software\Wine\AppDefaults\Bannerlord.exe\DllOverrides"#: dlls
        ])
    }

    private func resolve(_ route: Object, source: Object? = nil) throws -> Object {
        try BundledData.resolve(route, id: "fixture", profiles: ["stable", "preview"],
                                installers: ["setup": source ?? ["url": url, "sha256": checksum]])
    }

    func testResolvesActiveProfilesAndInstallersWithoutRewritingHistory() throws {
        let past = [["engine": "retired"]]
        let preview: Object = ["engine": "preview", "steps": [installer]]
        let resolved = try resolve(["engine": "stable", "steps": [installer], "history": past, "previewRoute": preview])
        XCTAssertEqual(resolved["history"] as? [[String: String]], past)
        for route in [resolved, try XCTUnwrap(resolved["previewRoute"] as? Object)] {
            let item = try XCTUnwrap((route["steps"] as? [Object])?.first)
            XCTAssertNil(item["package"])
            XCTAssertEqual(item["args"] as? [String], ["/quiet"])
            XCTAssertEqual(item["url"] as? String, url)
            XCTAssertEqual(item["sha256"] as? String, checksum)
        }
    }

    func testRejectsMissingPackagesAndRecipeSourceOverrides() throws {
        XCTAssertThrowsError(try resolve(["engine": "unknown"]))
        XCTAssertThrowsError(try resolve(["previewRoute": ["engine": "unknown"]]))
        for field in ["url", "sha256", "package"] {
            var step = installer
            step[field] = field == "package" ? "missing" : NSNull()
            XCTAssertThrowsError(try resolve(["steps": [step]]), field)
        }
    }

    func testOnlyExplicitlyRollingInstallersAllowNullChecksums() throws {
        let route: Object = ["steps": [installer]]
        let invalid: [Object] = [
            ["url": url, "sha256": NSNull()],
            ["url": url, "sha256": String(repeating: "z", count: 64)],
            ["url": url, "sha256": checksum + "\n"],
            ["url": url, "rolling": true],
            ["url": url, "rolling": true, "sha256": checksum],
            ["url": "http://example.test/tool.exe", "sha256": checksum],
            ["url": "https://name@example.test/tool.exe", "sha256": checksum]
        ]
        for source in invalid { XCTAssertThrowsError(try resolve(route, source: source)) }
        let result = try resolve(route, source: ["url": url, "rolling": true, "sha256": NSNull()])
        XCTAssertTrue((result["steps"] as? [Object])?.first?["sha256"] is NSNull)
    }

    func testExportUsesExactlyTheDataConsumedByTheApp() throws {
        let data = try BundledData.shared
        XCTAssertEqual(data.engines.first?.id, data.defaultEngine.id)
        XCTAssertEqual(try data.manifestJSON(), try data.manifestJSON(data.defaultEngine.id))
        XCTAssertThrowsError(try data.manifestJSON("../unknown"))
        XCTAssertThrowsError(try data.recipeJSON("../unknown"))
        for engine in data.engines {
            let exported = try JSONDecoder.peat.decode(EngineManifest.self, from: data.manifestJSON(engine.id))
            XCTAssertEqual(exported.id, engine.id)
            try exported.validate()
        }
        for (id, recipe) in data.recipes {
            let exported = try JSONDecoder.peat.decode(Recipe.self, from: data.recipeJSON(id))
            XCTAssertEqual(exported.id, recipe.id)
            XCTAssertEqual(exported.steps.count, recipe.steps.count)
        }
    }

    func testDevelopmentAndReleaseUseTheirOwnHomesAndLinks() throws {
        #if DEBUG
        XCTAssertEqual(PeatIdentity.name, "Peat Dev")
        XCTAssertEqual(PeatIdentity.bundleID, "de.himbeles.Peat.dev")
        XCTAssertEqual(PlayLink.scheme, "peat-dev")
        XCTAssertNil(PlayLink.parse(try XCTUnwrap(URL(string: "peat://play/steam/620"))))
        #else
        XCTAssertEqual(PeatIdentity.name, "Peat")
        XCTAssertEqual(PeatIdentity.bundleID, "de.himbeles.Peat")
        XCTAssertEqual(PlayLink.scheme, "peat")
        XCTAssertNil(PlayLink.parse(try XCTUnwrap(URL(string: "peat-dev://play/steam/620"))))
        #endif
        XCTAssertNil(PlayLink.parse(try XCTUnwrap(URL(string: "highball://play/steam/620"))))
        XCTAssertEqual(PeatPaths.defaultHome.lastPathComponent, PeatIdentity.name)
        XCTAssertEqual(MacAppStub.folder().lastPathComponent, PeatIdentity.name)
        XCTAssertEqual(WineLoaderHelper.bundleIdentifier, PeatIdentity.bundleID + ".WineLoader")
        XCTAssertEqual(Bundle(for: Self.self).bundleIdentifier, PeatIdentity.bundleID + ".Tests")
        let stubID = MacAppStub.bundleID(for: "steam:620")
        XCTAssertEqual(stubID, PeatIdentity.bundleID + ".stub.steam-620")
        let plist = MacAppStub.infoPlist(appName: "Portal 2", bundleID: stubID)
        let info = try PropertyListSerialization.propertyList(from: Data(plist.utf8), format: nil) as? Object
        XCTAssertEqual(info?["CFBundleIdentifier"] as? String, stubID)
        XCTAssertEqual(info?["LSMinimumSystemVersion"] as? String, "27.0")
    }

    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testWindowsHelpersMatchPinnedRuntimeBuild() throws {
        let checksums = [
            "EpicGamesLauncher.exe": "d8dfbfe0d38ce284525cdba16fa4462f00435414d5a6651d34f16d04297b1c51",
            "highball-discord-bridge.exe": "25d7a30039f4fe79c48eae071d501fe9a7b241da97e7d45030d967f9096d5958"
        ]
        for (file, expected) in checksums {
            let bytes = try Data(contentsOf: repository.appending(path: "Vendor/Windows/\(file)"))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, expected, file)
        }
    }

    func testStringCatalogPreservesFormatArgumentsAndLineBreaks() throws {
        // Positional translations can rearrange arguments, but must keep their types.
        func signature(_ text: String) -> [String] {
            var next = 0
            return text.matches(of: #/%(?:(\d+)\$)?([-+0#]*\d*(?:\.\d+)?(?:ll|l|z)?[@diufgs])|%%/#).map { match in
                guard let specifier = match.2 else { return "%%" }
                if let position = match.1 { return "\(position):\(specifier)" }
                next += 1
                return "\(next):\(specifier)"
            }.sorted()
        }
        let file = repository.appending(path: "Packages/PeatKit/Sources/PeatKit/Resources/Localizable.xcstrings")
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? Object)
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Object])
        XCTAssertFalse(strings.isEmpty)
        for (key, entry) in strings {
            let translations = try XCTUnwrap(entry["localizations"] as? [String: Object], key)
            let sourceSignature = signature(key)
            let sourceNewlines = key.filter(\.isNewline)
            for (locale, data) in translations {
                let translated = try XCTUnwrap((data["stringUnit"] as? Object)?["value"] as? String, key)
                let context = "\(locale) \(key)"
                XCTAssertEqual(sourceSignature, signature(translated), context)
                XCTAssertEqual(sourceNewlines, translated.filter(\.isNewline), context)
                let language = try XCTUnwrap(L10n.Language(rawValue: locale))
                XCTAssertEqual(L10n.translate(key, language: language), translated, context)
            }
        }
    }
}
