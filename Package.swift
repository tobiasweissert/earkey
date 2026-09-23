// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EarKey",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "EarKey",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("IOKit"),
                .linkedFramework("MediaPlayer"),
            ]
        ),
        .testTarget(name: "EarKeyTests", dependencies: ["EarKey"])
    ]
)
