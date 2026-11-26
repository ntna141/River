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
        .package(url: "https://github.com/loro-dev/loro-swift", exact: "1.19.1"),
        .package(path: "../../Gemmbeddings"),
    ],
    targets: [
        .target(
            name: "RiverKit",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Loro", package: "loro-swift"),
                .product(name: "Gemmbeddings", package: "Gemmbeddings"),
            ],
            swiftSettings: [.enableUpcomingFeature("InternalImportsByDefault")]
        ),
        .testTarget(
            name: "RiverKitTests",
            dependencies: [
                "RiverKit",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Loro", package: "loro-swift"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
