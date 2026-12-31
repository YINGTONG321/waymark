// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SelfspaceCrypto",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "SelfspaceCrypto", targets: ["SelfspaceCrypto"])
    ],
    targets: [
        .target(name: "SelfspaceCrypto"),
        .testTarget(name: "SelfspaceCryptoTests", dependencies: ["SelfspaceCrypto"])
    ]
)
