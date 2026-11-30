// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "mousemaster",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "mousemaster",
            path: "Sources/mousemaster",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
