// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TidyBar",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "TidyCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "TidyBar", dependencies: ["TidyCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "TidyCoreTests", dependencies: ["TidyCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
