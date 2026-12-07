// swift-tools-version: 6.0
import PackageDescription

// Command-line build (`swift run JoesMacMonitor`). The Xcode project is the primary build and the
// only one that runs tests. SwiftPM cannot mix C and Swift in one target, so the SMC bridge is separate.
let package = Package(
    name: "JoesMacMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "JoesMacMonitor", targets: ["JoesMacMonitor"])
    ],
    targets: [
        .target(
            name: "SMCBridge",
            path: "Sources/SMCBridge",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "JoesMacMonitor",
            dependencies: ["SMCBridge"],
            exclude: ["JoesMacMonitor-Bridging-Header.h", "Resources/AppIcon.icon"]
        )
    ]
)
