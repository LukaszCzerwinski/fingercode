// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CandidateA",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../Support"),
        .package(url: "https://github.com/CodeEditApp/CodeEditSourceEditor", exact: "0.15.2"),
    ],
    targets: [
        .executableTarget(
            name: "CandidateA",
            dependencies: [
                .product(name: "SpikeSupport", package: "Support"),
                .product(name: "CodeEditSourceEditor", package: "CodeEditSourceEditor"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
