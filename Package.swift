// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JoesMacMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "JoesMacMonitor", targets: ["JoesMacMonitor"])
    ],
    targets: [
        .executableTarget(name: "JoesMacMonitor")
    ]
)
