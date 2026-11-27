// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GTAOverlay",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "GTAOverlay", targets: ["GTAOverlay"])],
    targets: [
        .executableTarget(name: "GTAOverlay"),
        .testTarget(name: "GTAOverlayTests", dependencies: ["GTAOverlay"])
    ]
)
