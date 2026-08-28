// swift-tools-version: 6.2
import PackageDescription

// Library targets stay NON-isolated on purpose: MugaKit is pure logic that runs off the
// main thread (parsing a 2.4 GB corpus), so defaulting it to @MainActor would be wrong.
// Only the app target gets SE-0466 default MainActor isolation.
let libSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    // SPM library targets do NOT get SE-0461 for free; opt in so `nonisolated async`
    // stays on the caller's actor and off-actor work must say `@concurrent` out loud.
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .strictMemorySafety(),
]

let appSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "muga",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MugaKit", targets: ["MugaKit"]),
        .executable(name: "muga", targets: ["muga"]),
        .executable(name: "muga-cli", targets: ["muga-cli"]),
        .executable(name: "muga-statusline", targets: ["muga-statusline"]),
    ],
    targets: [
        .target(
            name: "MugaKit",
            // .copy, not .process: the pricing table must land byte-identical.
            resources: [.copy("Pricing/model-prices.json")],
            swiftSettings: libSettings
        ),
        .executableTarget(
            name: "muga",
            dependencies: ["MugaKit"],
            swiftSettings: appSettings
        ),
        .executableTarget(
            name: "muga-cli",
            dependencies: ["MugaKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "muga-statusline",
            dependencies: ["MugaKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MugaKitTests",
            dependencies: ["MugaKit"],
            swiftSettings: libSettings
        ),
    ]
)
