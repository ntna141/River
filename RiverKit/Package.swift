// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RiverKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "RiverKit", targets: ["RiverKit"]),
    ],
    dependencies: [
        .package(path: "../../VecStore"),
        .package(path: "../../Gemmbeddings"),
    ],
    targets: [
        .target(
            name: "RiverKit",
            dependencies: [
                .product(name: "VecStore", package: "VecStore"),
                .product(name: "Gemmbeddings", package: "Gemmbeddings"),
            ]
        ),
        .testTarget(name: "RiverKitTests", dependencies: ["RiverKit"]),
    ],
    swiftLanguageModes: [.v6]
)
