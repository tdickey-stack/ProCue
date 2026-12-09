// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "ProCue", platforms: [.macOS(.v13)],
    products: [.executable(name: "ProCue", targets: ["ProCue"])],
    dependencies: [.package(path: "Vendor/libltc")],
    targets: [
        .binaryTarget(name: "Sparkle", path: "Vendor/Sparkle/Sparkle.xcframework"),
        .target(name: "ProCueCore"),
        .target(name: "AudioBridge", dependencies: [.product(name: "LTC", package: "libltc")], linkerSettings: [.linkedFramework("CoreAudio"), .linkedFramework("AudioUnit"), .linkedFramework("AudioToolbox")]),
        .executableTarget(name: "ProCue", dependencies: ["ProCueCore", "AudioBridge", "Sparkle"], linkerSettings: [.linkedFramework("AVFoundation")]),
        .testTarget(name: "ProCueTests", dependencies: ["ProCue", "ProCueCore", "AudioBridge", .product(name: "LTC", package: "libltc")])
    ], cLanguageStandard: .c11
)
