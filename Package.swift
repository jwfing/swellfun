// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwellFun",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "SwellFunCore", targets: ["SwellFunCore"]),
        .executable(name: "swellfun", targets: ["SwellFunCLI"]),
        .executable(name: "SwellFunDesktop", targets: ["SwellFunDesktop"])
    ],
    targets: [
        .target(name: "SwellFunCore"),
        .executableTarget(name: "SwellFunCLI", dependencies: ["SwellFunCore"]),
        .executableTarget(name: "SwellFunDesktop", dependencies: ["SwellFunCore"]),
        .testTarget(name: "SwellFunCoreTests", dependencies: ["SwellFunCore"])
    ]
)
