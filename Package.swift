// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwiftTick",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SwiftTickCore", targets: ["SwiftTickCore"]),
        .executable(name: "SwiftTick", targets: ["SwiftTick"]),
        .executable(name: "swifttick-mcp", targets: ["SwiftTickMCP"])
    ],
    targets: [
        .target(name: "SwiftTickCore"),
        .executableTarget(name: "SwiftTick", dependencies: ["SwiftTickCore"]),
        .executableTarget(name: "SwiftTickMCP", dependencies: ["SwiftTickCore"]),
        .testTarget(name: "SwiftTickCoreTests", dependencies: ["SwiftTickCore", "SwiftTickMCP"])
    ]
)
