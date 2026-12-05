// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AyuUI",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "AyuUI",
            targets: ["AyuUI"]
        ),
    ],
    dependencies: [
        .package(path: "../AyuSettings"),
        .package(path: "../AyuCore"),
    ],
    targets: [
        .target(
            name: "AyuUI",
            dependencies: [
                "AyuSettings",
                "AyuCore",
            ],
            path: "Sources"
        ),
        .testTarget(
            name: "AyuUITests",
            dependencies: [
                "AyuUI",
                "AyuSettings",
                "AyuCore",
            ],
            path: "Tests"
        ),
    ]
)
