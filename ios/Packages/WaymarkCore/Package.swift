// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "WaymarkCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "WaymarkCore", targets: ["WaymarkCore"])
    ],
    dependencies: [
        .package(path: "../SelfspaceCrypto")
    ],
    targets: [
        .target(
            name: "WaymarkCore",
            dependencies: ["SelfspaceCrypto"]
        ),
        .testTarget(
            name: "WaymarkCoreTests",
            dependencies: ["WaymarkCore", "SelfspaceCrypto"]
        )
    ]
)
