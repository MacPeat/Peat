// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "PeatCatalog",
    platforms: [.macOS(.v27)],
    products: [.library(name: "PeatCatalog", targets: ["PeatCatalog"])],
    targets: [
        .target(
            name: "PeatCatalog",
            path: ".",
            exclude: ["Tests", "README.md"],
            sources: ["Sources"],
            resources: [.copy("catalog.json"), .copy("packages"), .copy("profiles")]
        ),
        .testTarget(name: "PeatCatalogTests", dependencies: ["PeatCatalog"])
    ],
    swiftLanguageModes: [.v6]
)
