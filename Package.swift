// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Glimpse",
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "Common"),
        .executableTarget(name: "Glimpse", dependencies: ["Common"]),
    ]
)
