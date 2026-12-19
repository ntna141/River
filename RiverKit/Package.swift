// swift-tools-version: 6.0
import Foundation
import PackageDescription

let sibling = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Gemmbeddings").standardizedFileURL
let gemmbeddings: Package.Dependency = FileManager.default.fileExists(atPath: sibling.appendingPathComponent("Package.swift").path)
    ? .package(path: "../../Gemmbeddings")
    : .package(url: "https://github.com/ntna141/Gemmbeddings", branch: "main")

let package = Package(
    name: "RiverKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "RiverKit", targets: ["RiverKit"]),
        .library(name: "RiverWebKit", targets: ["RiverWebKit"]),
        .library(name: "RiverCore", targets: ["RiverCore"]),
        .library(name: "RiverUI", targets: ["RiverUI"]),
        .library(name: "RiverMacKit", targets: ["RiverMacKit"]),
        .library(name: "RiverHelperKit", targets: ["RiverHelperKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.6.0"),
        .package(url: "https://github.com/loro-dev/loro-swift", exact: "1.19.1"),
        gemmbeddings,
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
        .target(name: "RiverWebKit", dependencies: ["RiverKit"], resources: [.copy("Resources/extractor.js")]),
        .target(name: "RiverUI"),
        .target(name: "RiverCore", dependencies: ["RiverKit", "RiverUI"]),
        .target(name: "RiverHelperKit"),
        .target(name: "RiverMacKit", dependencies: ["RiverKit", "RiverCore", "RiverHelperKit"], resources: [.copy("clutter.bin")]),
        .testTarget(
            name: "RiverKitTests",
            dependencies: [
                "RiverKit",
                "RiverCore",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Loro", package: "loro-swift"),
            ]
        ),
        .testTarget(name: "RiverWebKitTests", dependencies: ["RiverWebKit", "RiverKit", "RiverCore"]),
        .testTarget(name: "RiverMacKitTests", dependencies: ["RiverMacKit", "RiverCore", "RiverKit", "RiverHelperKit"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
