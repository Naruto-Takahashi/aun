// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "aun",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "AunCore", targets: ["AunCore"]),
        .executable(name: "aun-bench", targets: ["aun-bench"]),
    ],
    targets: [
        .target(name: "AunCore"),
        .executableTarget(name: "aun-bench", dependencies: ["AunCore"]),
        .testTarget(name: "AunCoreTests", dependencies: ["AunCore"]),
    ]
)
