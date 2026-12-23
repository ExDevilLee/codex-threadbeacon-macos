// swift-tools-version: 6.1

import PackageDescription

let languageModes: [SwiftLanguageMode] = [.v6]

let package = Package(
    name: "ThreadBeacon",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ThreadBeacon", targets: ["ThreadBeacon"])
    ],
    dependencies: [
        .package(url: "https://github.com/facebook/zstd.git", revision: "916e8e70b33317d469a41ee837e47317807815c8")
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(
            name: "ThreadBeaconCore",
            dependencies: ["CSQLite", .product(name: "libzstd", package: "zstd")]
        ),
        .executableTarget(
            name: "ThreadBeacon",
            dependencies: ["ThreadBeaconCore"],
            resources: [.process("../../Resources/Localizable.xcstrings")]
        ),
        .executableTarget(
            name: "ThreadBeaconTests",
            dependencies: ["ThreadBeaconCore", "CSQLite", .product(name: "libzstd", package: "zstd")],
            path: "Tests/ThreadBeaconTests"
        ),
        .executableTarget(
            name: "ThreadBeaconProbe",
            dependencies: ["ThreadBeaconCore"],
            path: "Tools/ThreadBeaconProbe"
        )
    ],
    swiftLanguageModes: languageModes
)
