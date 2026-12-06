// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RecompStudio",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "RecompStudio",
            path: "Sources/RecompStudio"
        )
    ]
)
