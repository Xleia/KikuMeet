// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "AsakaiCore",
    products: [.library(name: "AsakaiCore", targets: ["AsakaiCore"])],
    targets: [.target(name: "AsakaiCore", path: "Core"),
              .testTarget(name: "AsakaiCoreTests", dependencies: ["AsakaiCore"], path: "Tests")]
)
