// swift-tools-version:6.0

import PackageDescription

let package = Package(
    name: "ReentryGuard",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "ReentryGuard",
            targets: ["ReentryGuard"]
        ),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "ReentryGuard"
        ),
        .testTarget(
            name: "ReentryGuardTests",
            dependencies: ["ReentryGuard"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
