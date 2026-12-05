// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AyuSettings",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "AyuSettings",
            targets: ["AyuSettings"]
        ),
    ],
    targets: [
        .target(
            name: "AyuSettings",
            path: "Sources"
        ),
        .testTarget(
            name: "AyuSettingsTests",
            dependencies: ["AyuSettings"],
            path: "Tests"
        ),
    ]
)
