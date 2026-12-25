// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "xPaste",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "xPaste",
            path: "Sources/xPaste",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3"), .linkedFramework("Carbon")]
        )
    ]
)
