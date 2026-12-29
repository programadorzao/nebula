// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Nebula",
    platforms: [
        .macOS(.v26)
    ],
    targets: [
        .executableTarget(
            name: "Nebula",
            path: "Sources/Nebula",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
