// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "XerKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "XerKit", targets: ["XerKit"]),
        .executable(name: "xerkit", targets: ["xerkit-cli"]),
    ],
    targets: [
        .target(name: "XerKit"),
        .executableTarget(name: "xerkit-cli", dependencies: ["XerKit"]),
        .testTarget(name: "XerKitTests", dependencies: ["XerKit"]),
    ]
)
