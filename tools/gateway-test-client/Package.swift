// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "gateway-test-client",
    platforms: [.macOS("14.0")],
    dependencies: [.package(name: "BridgeProtocol", path: "../../packages/protocol/swift")],
    targets: [
        .executableTarget(
            name: "gateway-test-client",
            dependencies: [.product(name: "BridgeProtocol", package: "BridgeProtocol")]
        ),
    ]
)
