// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LiteTab",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LiteTab", targets: ["LiteTab"])
    ],
    targets: [
        .executableTarget(
            name: "LiteTab",
            path: "Sources/LiteTab",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
