// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpikeSupport",
    platforms: [.macOS(.v15)],
    products: [.library(name: "SpikeSupport", targets: ["SpikeSupport"])],
    targets: [.target(name: "SpikeSupport", swiftSettings: [.swiftLanguageMode(.v6)])]
)
