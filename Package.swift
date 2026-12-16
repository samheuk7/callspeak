// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacTTSApp",
    defaultLocalization: "ko",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "MacTTSCore", targets: ["MacTTSCore"]),
        .executable(name: "MacTTSApp", targets: ["MacTTSApp"])
    ],
    targets: [
        .target(
            name: "MacTTSCore",
            path: "Sources/MacTTSCore",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Speech"),
                .linkedFramework("ScreenCaptureKit")
            ]
        ),
        .executableTarget(
            name: "MacTTSApp",
            dependencies: ["MacTTSCore"],
            path: "Sources/MacTTSApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio")
            ]
        ),
        .testTarget(
            name: "MacTTSCoreTests",
            dependencies: ["MacTTSCore"],
            path: "Tests/MacTTSCoreTests"
        )
    ]
)
