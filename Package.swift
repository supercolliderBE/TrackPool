// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TrackPool",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "TrackPool",
            path: "Sources/TrackPool",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
