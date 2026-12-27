// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "simplefin-swift",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [
        .library(name: "SimpleFIN", targets: ["SimpleFIN"])
    ],
    targets: [
        .target(name: "SimpleFIN"),
        .testTarget(name: "SimpleFINTests", dependencies: ["SimpleFIN"])
    ]
)
