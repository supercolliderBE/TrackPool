// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TrackPool",
    platforms: [.macOS(.v14)],
    targets: [
        // LAME MP3 encoder (LGPL). Built against Homebrew's lame (`brew install lame`); build.sh copies the
        // dylib into the app bundle, so the finished app needs nothing installed.
        .systemLibrary(name: "CLame", path: "Sources/CLame"),
        .executableTarget(
            name: "TrackPool",
            dependencies: ["CLame"],
            path: "Sources/TrackPool",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .unsafeFlags(["-L/opt/homebrew/opt/lame/lib"]),
            ]
        )
    ]
)
