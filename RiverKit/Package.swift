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
        .library(name: "RiverLibrary", targets: ["RiverLibrary"]),
        .library(name: "RiverWeb", targets: ["RiverWeb"]),
        .library(name: "RiverDesign", targets: ["RiverDesign"]),
        .library(name: "RiverImages", targets: ["RiverImages"]),
        .library(name: "RiverEditor", targets: ["RiverEditor"]),
        .library(name: "RiverGrid", targets: ["RiverGrid"]),
        .library(name: "RiverPanes", targets: ["RiverPanes"]),
        .library(name: "RiverUI", targets: ["RiverUI"]),
        .library(name: "RiverHelperLink", targets: ["RiverHelperLink"]),
        .library(name: "RiverMacCapture", targets: ["RiverMacCapture"]),
        .library(name: "RiverCLI", targets: ["RiverCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.6.0"),
        .package(url: "https://github.com/loro-dev/loro-swift", exact: "1.19.1"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.21"),
        gemmbeddings,
    ],
    targets: [
        .target(
            name: "RiverLibrary",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Loro", package: "loro-swift"),
                .product(name: "Gemmbeddings", package: "Gemmbeddings"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ],
            swiftSettings: [.enableUpcomingFeature("InternalImportsByDefault")]
        ),
        .target(name: "RiverWeb", dependencies: ["RiverLibrary"], resources: [.copy("Resources/extractor.js")]),
        .target(name: "RiverDesign"),
        .target(name: "RiverImages"),
        .target(name: "RiverEditor"),
        .target(name: "RiverGrid", dependencies: ["RiverDesign", "RiverImages"]),
        .target(name: "RiverPanes", dependencies: ["RiverDesign"]),
        .target(
            name: "RiverUI",
            dependencies: [
                "RiverLibrary", "RiverDesign", "RiverImages", "RiverEditor", "RiverGrid",
                .target(name: "RiverHelperLink", condition: .when(platforms: [.macOS])),
            ]
        ),
        .target(name: "RiverHelperLink"),
        .target(name: "RiverMacCapture", dependencies: ["RiverLibrary", "RiverHelperLink"], resources: [.copy("clutter.bin")]),
        .target(name: "RiverCLI", dependencies: ["RiverLibrary", "RiverHelperLink"]),
        .testTarget(
            name: "RiverLibraryTests",
            dependencies: [
                "RiverLibrary",
                "RiverUI",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Loro", package: "loro-swift"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ]
        ),
        .executableTarget(name: "RiverBench", dependencies: ["RiverImages", "RiverEditor", "RiverGrid", "RiverPanes"], path: "Bench"),
        .testTarget(name: "RiverImagesTests", dependencies: ["RiverImages"]),
        .testTarget(name: "RiverEditorTests", dependencies: ["RiverEditor"]),
        .testTarget(name: "RiverGridTests", dependencies: ["RiverGrid", "RiverImages"]),
        .testTarget(name: "RiverPanesTests", dependencies: ["RiverPanes"]),
        .testTarget(name: "RiverUIModelTests", dependencies: ["RiverUI", "RiverLibrary", "RiverWeb", "RiverHelperLink"]),
        .testTarget(name: "RiverWebTests", dependencies: ["RiverWeb", "RiverLibrary", "RiverUI"]),
        .testTarget(name: "RiverMacCaptureTests", dependencies: ["RiverMacCapture", "RiverLibrary", "RiverHelperLink"], resources: [.copy("Fixtures")]),
        .testTarget(name: "RiverCLITests", dependencies: ["RiverCLI", "RiverLibrary"]),
    ],
    swiftLanguageModes: [.v6]
)
