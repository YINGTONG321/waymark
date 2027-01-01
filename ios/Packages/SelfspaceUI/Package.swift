// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SelfspaceUI",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "SelfspaceUI", targets: ["SelfspaceUI"])
    ],
    targets: [
        .target(name: "SelfspaceUI")
    ]
)
