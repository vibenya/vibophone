// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BlueHour",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "MusicCore", targets: ["MusicCore"])],
    targets: [
        .target(name: "MusicCore"),
        .testTarget(name: "MusicCoreTests", dependencies: ["MusicCore"])
    ],
    swiftLanguageModes: [.v5]
)
