// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Driftlight",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Driftlight", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
