// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LarkFMInfrastructure",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "LarkFMInfrastructure", targets: ["LarkFMInfrastructure"]),
    ],
    dependencies: [
        .package(path: "../LarkFMCore"),
    ],
    targets: [
        .target(
            name: "LarkFMInfrastructure",
            dependencies: [
                .product(name: "LarkFMCore", package: "LarkFMCore"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "LarkFMInfrastructureTests",
            dependencies: ["LarkFMInfrastructure"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "LarkFMInfrastructureSchemaTests",
            dependencies: [
                "LarkFMInfrastructure",
                .product(name: "LarkFMCore", package: "LarkFMCore"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
