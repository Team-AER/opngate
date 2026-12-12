// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "OpnGateKit",
    platforms: [.iOS("26.0"), .macOS(.v15)],
    products: [.library(name: "OpnGateKit", targets: ["OpnGateKit"])],
    targets: [.target(name: "OpnGateKit"),
              .testTarget(name: "KitTests", dependencies: ["OpnGateKit"], path: "TestsKit")]
)
