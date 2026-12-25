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
        .package(path: "../PeatCatalog"),
        .package(url: "https://github.com/facebook/zstd.git", from: "1.6.0"),
        .package(url: "https://github.com/MacPeat/peat-compatibility.git", revision: "cbf9d185de0633c184265b16e7b9f57b8e459405"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2")
    ],
    targets: [
        .target(name: "PeatRuntimes"),
        .target(name: "PeatResolver", dependencies: ["PeatRuntimes"]),
        .target(
            name: "PeatKit",
            dependencies: [
                "PeatRuntimes", "PeatResolver",
                .product(name: "libzstd", package: "zstd"),
                .product(name: "PeatCatalog", package: "PeatCatalog"),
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
