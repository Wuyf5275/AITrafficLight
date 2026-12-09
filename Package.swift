// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AITrafficLight",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AITrafficLightCore",
            targets: ["AITrafficLightCore"]
        ),
        .executable(
            name: "AITrafficLight",
            targets: ["AITrafficLight"]
        )
    ],
    targets: [
        .target(
            name: "AITrafficLightCore",
            path: "Sources/AITrafficLightCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "AITrafficLight",
            dependencies: ["AITrafficLightCore"],
            path: "Sources/AITrafficLightApp",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "AITrafficLightTests",
            dependencies: ["AITrafficLightCore"],
            path: "Tests/AITrafficLightTests"
        )
    ]
)
