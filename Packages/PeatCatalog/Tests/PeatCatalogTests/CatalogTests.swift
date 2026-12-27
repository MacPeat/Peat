import Foundation
import PeatCatalog
import XCTest

final class CatalogTests: XCTestCase {
    private typealias Object = [String: Any]

    private func files(_ directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
    }

    private func read(_ file: URL) throws -> Object {
        let data = try Data(contentsOf: file)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object, file.path)
        XCTAssertFalse(object.isEmpty, file.path)
        return object
    }

    func testPackageSources() throws {
        for file in try files(CatalogResources.packages) {
            let installer = file.lastPathComponent == "installers.json"
            for (key, value) in try read(file) {
                let name = "\(file.lastPathComponent)/\(key)"
                let source = try XCTUnwrap(value as? Object, name)
                let raw = try XCTUnwrap(source["url"] as? String, name)
                let url = try XCTUnwrap(URL(string: raw), name)
                XCTAssertEqual(url.scheme, "https", name)
                XCTAssertNotNil(url.host, name)
                XCTAssertNil(url.user, name)
                XCTAssertNil(url.password, name)
                if installer {
                    XCTAssertTrue(Set(source.keys).isSubset(of: ["url", "sha256", "rolling"]), name)
                    if source["rolling"] as? Bool == true {
                        XCTAssertTrue(source["sha256"] is NSNull, name)
                        continue
                    }
                } else {
                    XCTAssertTrue(["engine", "frameworks", "runtime", "renderer", "patch", "tool"]
                        .contains(source["kind"] as? String ?? ""), name)
                }
                let digest = try XCTUnwrap(source["sha256"] as? String, name)
                XCTAssertNotNil(digest.range(of: "^[a-f0-9]{64}$", options: .regularExpression), name)
                if !installer { XCTAssertEqual(key.split(separator: "-").first, digest.prefix(12), name) }
            }
        }
    }

    func testEngineFamiliesOfferOneProfilePerArchitecture() throws {
        let index = try read(CatalogResources.metadata)
        let families = try XCTUnwrap(index["engineFamilies"] as? [Object])
        var names = Set<String>(), offered = Set<String>()
        for family in families {
            let name = try XCTUnwrap(family["id"] as? String)
            XCTAssertTrue(names.insert(name).inserted, name)
            let profiles = try XCTUnwrap(family["profiles"] as? [String], name)
            XCTAssertFalse(profiles.isEmpty)
            let labels = try XCTUnwrap(family["builtInGraphics"] as? [String: String], name)
            XCTAssertFalse(labels.isEmpty)
            var architectures = Set<String>()
            for id in profiles {
                XCTAssertTrue(offered.insert(id).inserted, id)
                let profile = try read(CatalogResources.profiles.appending(path: "\(id).json"))
                let arch = try XCTUnwrap(profile["arch"] as? String)
                XCTAssertTrue(architectures.insert(arch).inserted, name)
                let wine = try XCTUnwrap(family["name"] as? String)
                let version = try XCTUnwrap(family["version"] as? String)
                let translator = arch == "arm64" ? "FEX" : "Rosetta"
                XCTAssertEqual(profile["displayName"] as? String, "\(wine) + \(translator) · \(version)", id)
                switch profile["runtimeFamily"] as? String {
                case "wine": XCTAssertEqual(Set(labels.keys), ["wined3d"], id)
                case "metalSharp": XCTAssertEqual(Set(labels.keys), ["mullion", "dxvk", "vkd3d", "d3dmetal", "wined3d"], id)
                case nil where name == "fex":
                    XCTAssertEqual(arch, "arm64", id)
                    XCTAssertNil(profile["channel"], id)
                    XCTAssertEqual(Set(labels.keys), ["dxvk", "vkd3d", "wined3d"], id)
                default: XCTFail("Unexpected runtime family for \(id)")
                }
            }
        }
        XCTAssertTrue(offered.contains(try XCTUnwrap(index["defaultProfile"] as? String)))
    }

    func testCurrentWineProfilesShareOnePeatRuntime() throws {
        let index = try read(CatalogResources.metadata)
        let families = try XCTUnwrap(index["engineFamilies"] as? [Object])
        let packages = try read(CatalogResources.packages.appending(path: "runtime.json"))
        var runtimes = Set<String>()
        for id in ["crossover", "sikarugir"] {
            let family = try XCTUnwrap(families.first { $0["id"] as? String == id })
            let profileID = try XCTUnwrap((family["profiles"] as? [String])?.first)
            let profile = try read(CatalogResources.profiles.appending(path: "\(profileID).json"))
            let refs = try XCTUnwrap(profile["packages"] as? [String: String])
            runtimes.insert(try XCTUnwrap(refs["runtime"]))
        }
        XCTAssertEqual(runtimes.count, 1)
        let runtime = try XCTUnwrap(packages[try XCTUnwrap(runtimes.first)] as? Object)
        let url = try XCTUnwrap(runtime["url"] as? String)
        XCTAssertTrue(url.hasPrefix("https://github.com/MacPeat/peat-runtimes/releases/download/"))
        XCTAssertEqual(runtime["extract"] as? [String: String], ["subpath": "frameworks", "into": "frameworks"])
    }

    func testStandaloneDXVKUsesOnePeatArchiveForBothOverlays() throws {
        let index = try read(CatalogResources.metadata)
        let renderers = try XCTUnwrap(index["rendererPackages"] as? [String: Object])
        let releases = renderers.values.filter { $0["renderer"] as? String == "dxvk" && $0["standard"] as? Bool == true }
        XCTAssertEqual(releases.count, 1)
        let release = try XCTUnwrap(releases.first)
        let refs = try XCTUnwrap(release["packages"] as? [String: String])
        XCTAssertEqual(Set(refs.keys), ["dxvk", "d9vk"])
        let retired = try XCTUnwrap(index["installedOnlyArchives"] as? [String])
        var urls = Set<String>(), hashes = Set<String>()
        for (role, key) in refs {
            let packages = try read(CatalogResources.packages.appending(path: "\(role).json"))
            let source = try XCTUnwrap(packages[key] as? Object)
            let url = try XCTUnwrap(source["url"] as? String)
            let digest = try XCTUnwrap(source["sha256"] as? String)
            XCTAssertTrue(url.hasPrefix("https://github.com/MacPeat/peat-runtimes/releases/download/dxvk-"))
            XCTAssertFalse(retired.contains(digest))
            XCTAssertEqual(source["extract"] as? [String: String],
                           ["subpath": "renderers/\(role)", "into": "renderers/\(role)"])
            urls.insert(url)
            hashes.insert(digest)
        }
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(hashes.count, 1)
    }

    func testProfilesReferenceExistingPackages() throws {
        let index = try read(CatalogResources.metadata)
        XCTAssertEqual(index["formatVersion"] as? Int, 2)
        let defaultID = try XCTUnwrap(index["defaultProfile"] as? String)
        var packages: [String: Object] = [:]
        for file in try files(CatalogResources.packages) where file.lastPathComponent != "installers.json" {
            packages[file.deletingPathExtension().lastPathComponent] = try read(file)
        }
        let renderers = try XCTUnwrap(index["rendererPackages"] as? [String: Object])
        for (id, renderer) in renderers {
            let refs = try XCTUnwrap(renderer["packages"] as? [String: String], id)
            let mode = try XCTUnwrap(renderer["renderer"] as? String, id)
            XCTAssertTrue(["dxmt", "dxvk", "d3dmetal", "vkd3d", "mullion", "winemetalgl"].contains(mode), id)
            for wine in try XCTUnwrap(renderer["wine"] as? [String], id) {
                XCTAssertNotNil(packages["wine"]?[wine], id)
            }
            for (slot, key) in refs {
                let source = try XCTUnwrap(packages[slot]?[key] as? Object, id)
                XCTAssertEqual(source["kind"] as? String, "renderer", id)
            }
        }
        var ids = Set<String>()
        for file in try files(CatalogResources.profiles) {
            let profile = try read(file)
            let id = try XCTUnwrap(profile["id"] as? String)
            XCTAssertTrue(ids.insert(id).inserted, id)
            XCTAssertEqual(file.lastPathComponent, id + ".json")
            XCTAssertNotNil(id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression))
            XCTAssertTrue(["arm64", "x86_64"].contains(profile["arch"] as? String ?? ""))
            XCTAssertNil(profile["components"])
            XCTAssertNil(profile["$schema"])
            let refs = try XCTUnwrap(profile["packages"] as? [String: String])
            let wine = try XCTUnwrap(refs["wine"], id)
            if let family = profile["runtimeFamily"] as? String {
                XCTAssertTrue(["wine", "metalSharp"].contains(family), id)
                XCTAssertNil(profile["rendererPackages"], id)
                for (slot, key) in refs {
                    XCTAssertNotEqual((packages[slot]?[key] as? Object)?["kind"] as? String, "renderer", id)
                }
                if family == "wine" {
                    let defaults = renderers.filter { _, package in
                        package["arch"] as? String == profile["arch"] as? String
                            && (package["wine"] as? [String])?.contains(wine) == true
                            && package["standard"] as? Bool == true
                    }
                    XCTAssertEqual(defaults.compactMap { $0.value["renderer"] as? String }.sorted(), ["d3dmetal", "dxmt", "dxvk"], id)
                    XCTAssertNotNil(defaults["d3dmetal-4.0b4"], id)
                    XCTAssertEqual(renderers["d3dmetal-4.0b3"]?["standard"] as? Bool, false)
                }
            }
            for (role, key) in refs {
                let source = try XCTUnwrap(packages[role]?[key] as? Object, "\(id) requests \(role)/\(key)")
                if role == "wine" {
                    XCTAssertEqual(source["kind"] as? String, "engine")
                    XCTAssertNotEqual(source["optional"] as? Bool, true)
                    XCTAssertEqual((source["extract"] as? Object)?["into"] as? String, "engine")
                }
            }
        }
        XCTAssertTrue(ids.contains(defaultID))
    }
}
