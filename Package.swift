// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LoadLight",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "LoadLight",
            path: "Sources/LoadLight",
            linkerSettings: [
                .linkedFramework("IOKit")
            ]
        )
    ]
)
