// swift-tools-version: 6.0
// The app as a Swift package, for xtool: `scripts/xtool.sh dev build --ipa` builds it into an app on
// Linux or macOS. `project.yml` builds the same sources with Xcode.
import PackageDescription

let package = Package(
    name: "Albedo",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "Albedo", targets: ["Albedo"])
    ],
    dependencies: [
        .package(path: "AlbedoKit")
    ],
    targets: [
        .target(
            name: "Albedo",
            dependencies: ["AlbedoKit"],
            path: "Albedo",
            // Info.plist files go through xtool.yml; the String Catalog is compiled by Xcode only.
            exclude: ["Support", "Resources"],
            // Literata and Inter with their licences, registered at launch by AppFont.configure().
            resources: [.process("Fonts")]
        )
    ]
)
