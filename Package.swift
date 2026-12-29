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
    .target(
      name: "NoctalKit", dependencies: ["Policy"], exclude: ["LICENSE"],
      swiftSettings: [.swiftLanguageMode(.v6)]),
    .executableTarget(name: "Swoop", dependencies: ["Policy", "NoctalKit"]),
    .executableTarget(name: "AskSwoop", dependencies: ["Policy"]),
    .executableTarget(name: "ClaudeUsage", swiftSettings: [.swiftLanguageMode(.v6)]),
    .executableTarget(
      name: "VoiceWorker",
      dependencies: [
        "Policy",
        .product(name: "FluidAudio", package: "FluidAudio")
      ]),
    .testTarget(name: "PolicyTests", dependencies: ["Policy"]),
    .testTarget(
      name: "NoctalTests", dependencies: ["NoctalKit", "Policy", "ClaudeUsage"],
      swiftSettings: [.swiftLanguageMode(.v6)]),
  ],
  swiftLanguageModes: [.v5]
)
