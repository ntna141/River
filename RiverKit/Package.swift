// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RiverKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "RiverKit", targets: ["RiverKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.6.0"),
        .package(path: "../../Gemmbeddings"),
    ],
    targets: [
        .target(
            name: "RiverKit",
            dependencies: [
                "VecStore",
                .product(name: "Gemmbeddings", package: "Gemmbeddings"),
            ]
        ),
        .target(
            name: "VecStore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "RiverKitTests", dependencies: ["RiverKit"]),
        .testTarget(
            name: "VecStoreTests",
            dependencies: ["VecStore", .product(name: "GRDB", package: "GRDB.swift")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
