// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OmniFocusInsights",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "OmniFocusInsights", targets: ["OmniFocusInsights"])],
    targets: [
        .executableTarget(name: "OmniFocusInsights"),
        .testTarget(name: "OmniFocusInsightsTests", dependencies: ["OmniFocusInsights"])
    ]
)
