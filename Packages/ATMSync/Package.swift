// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ATMSync",
    platforms: [
        .iOS(.v18),
        .macOS(.v14)
    ],
    products: [
        .library(name: "ATMSync", targets: ["ATMSync"])
    ],
    targets: [
        .target(name: "ATMSync"),
        .testTarget(
            name: "ATMSyncTests",
            dependencies: ["ATMSync"]
        )
    ]
)
