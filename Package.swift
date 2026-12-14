// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CornerFan",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "CornerFan", path: "Sources/CornerFan")
    ]
)
