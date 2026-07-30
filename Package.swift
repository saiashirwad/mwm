// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "mwm",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "mwm",
            path: "Sources/mwm-demo"
        )
    ]
)
