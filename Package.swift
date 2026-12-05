// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TubePad",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "TubePadCore",
            targets: ["TubePadCore"]
        ),
        .executable(
            name: "TubePad",
            targets: ["TubePad"]
        )
    ],
    targets: [
        .target(
            name: "TubePadCore",
            resources: [
                .copy("Resources/Filters")
            ]
        ),
        .executableTarget(
            name: "TubePad",
            dependencies: ["TubePadCore"]
        ),
        .testTarget(
            name: "TubePadTests",
            dependencies: ["TubePadCore"]
        )
    ]
)
