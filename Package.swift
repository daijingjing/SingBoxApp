// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SingBoxApp",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SingBoxCore"),
        .executableTarget(name: "SingBoxApp", dependencies: ["SingBoxCore"]),
        .executableTarget(name: "singbox-helper", dependencies: ["SingBoxCore"]),
    ]
)
