// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tx-eval",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "tx-eval", path: "Sources"),
    ]
)
