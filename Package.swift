// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Swoop",
  platforms: [.macOS(.v14)],
  dependencies: [
    .package(
      url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["TTS"])
  ],
  targets: [
    .target(name: "Policy"),
    .executableTarget(name: "Swoop", dependencies: ["Policy"]),
    .executableTarget(
      name: "VoiceWorker",
      dependencies: [
        "Policy",
        .product(name: "FluidAudio", package: "FluidAudio")
      ]),
    .testTarget(name: "PolicyTests", dependencies: ["Policy"]),
  ],
  swiftLanguageModes: [.v5]
)
