// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Jarvis",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Jarvis", targets: ["Jarvis"]),
        .library(name: "JarvisCore", targets: ["JarvisCore"])
    ],
    dependencies: [
        // Pure ASR + VAD traits only (`traits: []` drops TTS, Diarizer & the 8 MB Rust xcframework)
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4", traits: []),
        .package(url: "https://github.com/Aeastr/SettingsKit.git", exact: "3.1.0"),
        .package(url: "https://github.com/portseif/bliss-ui.git", exact: "2.7.2")
    ],
    targets: [
        .target(
            name: "JarvisCore",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "SettingsKit", package: "SettingsKit"),
                .product(name: "BlissUI", package: "bliss-ui")
            ],
            path: "Sources/Jarvis",
            exclude: ["LipSync"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Speech"),
                .linkedFramework("CoreML"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreText"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "Jarvis",
            dependencies: ["JarvisCore"],
            path: "Sources/JarvisEntry"
        ),
        .testTarget(
            name: "JarvisTests",
            dependencies: ["JarvisCore"],
            path: "Tests/JarvisTests"
        )
    ]
)
