// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OhmMeter",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "OhmMeterCore", targets: ["OhmMeterCore"]),
        .executable(name: "OhmMeter", targets: ["OhmMeterApp"]),
        .executable(name: "ohms", targets: ["OhmMeterCLI"])
    ],
    targets: [
        .target(
            name: "OhmMeterCore",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("OSLog")
            ]
        ),
        .executableTarget(
            name: "OhmMeterApp",
            dependencies: ["OhmMeterCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "OhmMeterCLI",
            dependencies: ["OhmMeterCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
