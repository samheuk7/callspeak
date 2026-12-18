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
        // Small C wrapper over whisper.cpp (headers in Sources/CWhisper/whisper match the bundled
        // library). libwhisper.dylib is dlopen'd at runtime (see WhisperCaptionBackend), so nothing is linked here.
        .target(
            name: "CWhisper",
            path: "Sources/CWhisper"
        ),
        .target(
            name: "MacTTSCore",
            dependencies: ["CWhisper"],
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
