// swift-tools-version: 6.0
import PackageDescription

// Command-line test harness for the non-UI code in NoahOS/Core. The app compiles the same files directly
// through the Xcode project's NoahOS folder; this package only exists so `swift test` can run them.
let package = Package(
    name: "NoahOSCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(name: "NoahOSCore", path: "NoahOS/Core"),
        .testTarget(name: "NoahOSCoreTests", dependencies: ["NoahOSCore"], path: "Tests/NoahOSCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
