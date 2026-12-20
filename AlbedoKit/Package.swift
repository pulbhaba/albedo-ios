// swift-tools-version: 6.0
// App logic with no Apple-only frameworks, so `swift test` runs it on macOS and Linux alike.
import PackageDescription

let package = Package(
    name: "AlbedoKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AlbedoKit", targets: ["AlbedoKit"])
    ],
    targets: [
        .target(name: "AlbedoKit"),
        .testTarget(name: "AlbedoKitTests", dependencies: ["AlbedoKit"])
    ]
)
