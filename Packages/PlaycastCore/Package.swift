// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlaycastCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "PlaycastCore",
            targets: ["PlaycastCore"]
        ),
    ],
    targets: [
        .target(
            name: "PlaycastCore"
        ),
        .testTarget(
            name: "PlaycastCoreTests",
            dependencies: ["PlaycastCore"]
        ),
    ]
)
