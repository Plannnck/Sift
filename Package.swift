// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Sift",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Sift", targets: ["Sift"])],
    targets: [
        .target(name: "SiftCore"),
        .executableTarget(name: "Sift", dependencies: ["SiftCore"]),
        .testTarget(name: "SiftCoreTests", dependencies: ["SiftCore"])
    ]
)
