// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VideoAudioMerger",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "VideoAudioMerger", targets: ["VideoAudioMerger"]),
        .library(name: "VideoAudioMergerCore", targets: ["VideoAudioMergerCore"]),
    ],
    targets: [
        .target(
            name: "VideoAudioMergerCore"
        ),
        .executableTarget(
            name: "VideoAudioMerger",
            dependencies: ["VideoAudioMergerCore"]
        ),
        .executableTarget(
            name: "VideoAudioMergerCheck",
            dependencies: ["VideoAudioMergerCore"]
        ),
    ]
)
