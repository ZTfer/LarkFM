// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LarkFMCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "LarkFMCore", targets: ["LarkFMCore"]),
    ],
    targets: [
        .target(
            name: "LarkFMCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "LarkFMCoreTests",
            dependencies: ["LarkFMCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
