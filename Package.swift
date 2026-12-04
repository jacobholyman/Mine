// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EvSearch",
    platforms: [
        .macOS("14.4")
    ],
    products: [
        .library(name: "EvSearchCore", targets: ["EvSearchCore"]),
        .executable(name: "evsearch", targets: ["evsearch"]),
        .executable(name: "EvSearchApp", targets: ["EvSearchApp"]),
    ],
    targets: [
        .target(name: "EvSearchCore"),
        .executableTarget(name: "evsearch", dependencies: ["EvSearchCore"]),
        .executableTarget(name: "EvSearchApp", dependencies: ["EvSearchCore"]),
        .testTarget(name: "EvSearchCoreTests", dependencies: ["EvSearchCore"]),
    ]
)