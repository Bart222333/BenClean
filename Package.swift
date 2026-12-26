// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BenClean",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BenClean", targets: ["BenClean"])
    ],
    targets: [
        .executableTarget(
            name: "BenClean",
            path: "Sources/BenClean",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
