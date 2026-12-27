// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AmpliFiKit",
    platforms: [.macOS(.v14)],
    products: [.library(name: "AmpliFiKit", targets: ["AmpliFiKit"])],
    targets: [
        .target(name: "AmpliFiKit"),
        .testTarget(name: "AmpliFiKitTests", dependencies: ["AmpliFiKit"]),
    ]
)
