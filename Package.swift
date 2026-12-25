// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetWatch",
    platforms: [.macOS(.v13)],
    products: [.library(name: "NetWatchCore", targets: ["NetWatchCore"])],
    targets: [
        .target(name: "NetWatchCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "NetWatchCoreTests", dependencies: ["NetWatchCore"])
    ],
    swiftLanguageModes: [.v5]
)
