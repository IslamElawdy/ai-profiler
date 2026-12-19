// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AIProfilerBar",
    platforms: [.macOS(.v14)],
    targets: [
        // Everything testable without a UI: the wire format, the collector
        // process and the number formatting.
        .target(
            name: "ProfilerBarCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "AIProfilerBar",
            dependencies: ["ProfilerBarCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ProfilerBarCoreTests",
            dependencies: ["ProfilerBarCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
