// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AyuCore",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "AyuCore",
            targets: ["AyuCore"]
        ),
    ],
    dependencies: [
        .package(path: "../AyuSettings"),
        .package(path: "../sqlcipher"),
    ],
    targets: [
        .target(
            name: "AyuCore",
            dependencies: [
                "AyuSettings",
                "sqlcipher",
            ],
            path: "Sources"
        ),
        .testTarget(
            name: "AyuCoreTests",
            dependencies: [
                "AyuCore",
                "AyuSettings",
                "sqlcipher",
            ],
            path: "Tests"
        ),
    ]
)
