// swift-tools-version: 5.9
import PackageDescription

/// whisper.cpp 1.9.6, as published by its authors in build b5907 (Metal, Core ML, arm64 and x86_64).
let package = Package(
    name: "WhisperFramework",
    platforms: [.macOS("13.3")],
    products: [.library(name: "WhisperFramework", targets: ["whisper"])],
    targets: [
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip",
            checksum: "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"
        )
    ]
)
