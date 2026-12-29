// swift-tools-version: 6.2
import PackageDescription

// FluidAudio without its default traits. They add speech synthesis, speaker recognition and text
// normalization, none of which Govorun uses, and the synthesis brings data files under GPL-3.0,
// which must not get into the app. Xcode cannot turn traits off by itself, hence this package.
let package = Package(
    name: "SpeechModels",
    platforms: [.iOS(.v26)],
    products: [.library(name: "SpeechModels", targets: ["SpeechModels"])],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        .target(name: "SpeechModels", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")])
    ]
)
