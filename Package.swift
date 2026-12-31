// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KedvioWorkspace",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Installs new versions of the app. build-local.sh uses the copy SwiftPM downloads.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .executableTarget(name: "KedvioWorkspace", dependencies: [.product(name: "Sparkle", package: "Sparkle")]),
        .testTarget(
            name: "KedvioWorkspaceTests", dependencies: ["KedvioWorkspace"],
            path: "Tests/KedvioWorkspaceTests"),
    ]
)
