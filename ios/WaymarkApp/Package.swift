// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Waymark",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "Waymark", targets: ["Waymark"])
    ],
    dependencies: [
        .package(path: "../Packages/SelfspaceCrypto"),
        .package(path: "../Packages/SelfspaceUI"),
        .package(path: "../Packages/WaymarkCore")
    ],
    targets: [
        .target(
            name: "Waymark",
            dependencies: [
                "SelfspaceCrypto",
                "SelfspaceUI",
                "WaymarkCore"
            ],
            path: "Sources"
        )
    ]
)
