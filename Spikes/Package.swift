// swift-tools-version: 6.0
import PackageDescription

// Throwaway Phase 0 spikes. Apple frameworks only; no third-party dependencies.
let package = Package(
    name: "Phase0Spikes",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SpikeKit"),
        .executableTarget(name: "spike", dependencies: ["SpikeKit"]),
    ],
    swiftLanguageModes: [.v5]
)
