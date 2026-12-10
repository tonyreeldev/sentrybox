// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Sentrybox",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Sentrybox", targets: ["Sentrybox"]),
        .executable(name: "sentrybox-askpass", targets: ["sentrybox-askpass"]),
        .library(name: "SentryboxCore", targets: ["SentryboxCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.21.0"),
    ],
    targets: [
        .target(name: "SentryboxCore"),
        .target(name: "SentryboxVNC"),
        .executableTarget(name: "sentrybox-askpass", dependencies: ["SentryboxCore"]),
        .executableTarget(
            name: "Sentrybox",
            dependencies: ["SentryboxCore", "SentryboxVNC", .product(name: "SwiftTerm", package: "SwiftTerm")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "SentryboxCoreTests", dependencies: ["SentryboxCore"]),
        .testTarget(name: "SentryboxVNCTests", dependencies: ["SentryboxVNC"]),
        .testTarget(name: "SentryboxAppTests", dependencies: ["Sentrybox", "SentryboxCore", "SentryboxVNC"]),
    ]
)
