// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "PeatKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "PeatKit", targets: ["PeatKit"]),
        .library(name: "PeatCLI", targets: ["PeatCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/MacPeat/peat-catalog.git", from: "3.2.0"),
        .package(url: "https://github.com/MacPeat/peat-compatibility.git", from: "2.1.1"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2")
    ],
    targets: [
        .target(name: "PeatRuntimes"),
        .target(name: "PeatResolver", dependencies: ["PeatRuntimes"]),
        .target(
            name: "PeatKit",
            dependencies: [
                "PeatRuntimes", "PeatResolver",
                .product(name: "PeatCatalog", package: "peat-catalog"),
                .product(name: "PeatCompatibility", package: "peat-compatibility")
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "PeatCLI",
            dependencies: [
                "PeatKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        )
    ],
    swiftLanguageModes: [.v6]
)
