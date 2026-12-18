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
        // Header-only C module exposing the sherpa-onnx C API types.
        // The dylib is dlopen'd at runtime (see SherpaOnnxCaptionBackend), so nothing is linked here.
        .target(
            name: "CSherpaOnnx",
            path: "Sources/CSherpaOnnx"
        ),
        .target(
            name: "MacTTSCore",
            dependencies: ["CSherpaOnnx"],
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
