// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LloydsWealthKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "LloydsWealthKit", targets: ["LloydsWealthKit"]),
    ],
    targets: [
        .target(name: "LloydsWealthKit"),
        .testTarget(name: "LloydsWealthKitTests", dependencies: ["LloydsWealthKit"]),
    ]
)
