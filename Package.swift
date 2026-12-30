// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FocusBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "FocusBar", targets: ["FocusBar"])],
    targets: [
        .target(name: "TimerCore"),
        .executableTarget(name: "FocusBar", dependencies: ["TimerCore"]),
        .testTarget(name: "TimerCoreTests", dependencies: ["TimerCore"])
    ]
)
