// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Apple's Dynamic Island",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "Apple's Dynamic Island",
            targets: ["ApplesDynamicIsland"]
        )
    ],
    targets: [
        .executableTarget(
            name: "ApplesDynamicIsland",
            path: "ApplesDynamicIsland",
            exclude: [
                "Resources"
            ]
        ),
        .testTarget(
            name: "ApplesDynamicIslandTests",
            dependencies: ["ApplesDynamicIsland"],
            path: "ApplesDynamicIslandTests"
        )
    ]
)
