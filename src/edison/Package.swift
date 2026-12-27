// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "edison",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "edison", targets: ["EdisonApp"])
    ],
    targets: [
        .target(name: "ChargingSupport"),
        .executableTarget(
            name: "EdisonApp",
            dependencies: ["ChargingSupport"],
            path: "Sources/EdisonApp",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("EventKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "EdisonAppTests",
            dependencies: ["EdisonApp"],
            path: "Tests/EdisonAppTests"
        )
    ]
)
