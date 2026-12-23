// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Driftlight",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Driftlight", dependencies: ["SystemData"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "SystemData", exclude: ["Vendor/LICENSE.txt", "Vendor/README.md"], swiftSettings: [.swiftLanguageMode(.v5)])  // what fills the disk, see Vendor/README.md
    ]
)
