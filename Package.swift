// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "LyricsChordsKit",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "LyricsChordsKit", targets: ["LyricsChordsKit"])],
    targets: [
        .target(name: "LyricsChordsKit"),
        .testTarget(name: "LyricsChordsKitTests", dependencies: ["LyricsChordsKit"])
    ]
)
