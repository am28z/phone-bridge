// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BridgeProtocol",
    platforms: [
        // The app targets iOS 26. macOS is listed so `swift test` runs on the host.
        .iOS("26.0"),
        .macOS("14.0"),
    ],
    products: [
        .library(name: "BridgeProtocol", targets: ["BridgeProtocol"]),
    ],
    targets: [
        .target(name: "BridgeProtocol", path: "Sources/BridgeProtocol"),
        .testTarget(
            name: "BridgeProtocolTests",
            dependencies: ["BridgeProtocol"],
            path: "Tests/BridgeProtocolTests"
        ),
    ]
)
