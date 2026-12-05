// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "aun",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "AunCore", targets: ["AunCore"]),
        .executable(name: "aun-bench", targets: ["aun-bench"]),
        .executable(name: "aun-talk", targets: ["aun-talk"]),
        .executable(name: "aun-app", targets: ["aun-app"]),
    ],
    targets: [
        .target(name: "CVoicevox"),
        .target(name: "AunCore", dependencies: ["CVoicevox"]),
        .executableTarget(name: "aun-bench", dependencies: ["AunCore"]),
        .executableTarget(name: "aun-talk", dependencies: ["AunCore"]),
        .executableTarget(name: "aun-app", dependencies: ["AunCore"]),
        .testTarget(name: "AunCoreTests", dependencies: ["AunCore"]),
    ],
    swiftLanguageModes: [.v5]
)
