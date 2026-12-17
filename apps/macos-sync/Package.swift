// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GNXSync",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GNXSyncCore", targets: ["GNXSyncCore"]),
        .executable(name: "GNXSyncApp", targets: ["GNXSyncApp"])
    ],
    targets: [
        .target(
            name: "GNXSyncCore",
            path: "Sources/GNXSyncCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "GNXSyncApp",
            dependencies: ["GNXSyncCore"],
            path: "Sources/GNXSyncApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "GNXSyncCoreTests",
            dependencies: ["GNXSyncCore"],
            path: "Tests/GNXSyncCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
