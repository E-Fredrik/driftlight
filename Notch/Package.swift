// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Halo",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "Halo", swiftSettings: [.swiftLanguageMode(.v5)]),
              .executableTarget(name: "Modeler", swiftSettings: [.swiftLanguageMode(.v5)])]  // draws the 3D models, see Sources/Modeler
)
