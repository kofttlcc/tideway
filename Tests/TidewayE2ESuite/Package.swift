// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidewayE2ESuite",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(name: "Tideway", path: "../.."),
    ],
    targets: [
        .target(
            name: "E2EHarness",
            dependencies: [
                .product(name: "TidewayCore", package: "Tideway"),
                .product(name: "TidewayTestSupport", package: "Tideway"),
            ]
        ),
        .testTarget(
            name: "TidewayE2ESuiteTests",
            dependencies: [
                "E2EHarness",
                .product(name: "TidewayCore", package: "Tideway"),
                .product(name: "TidewayTestSupport", package: "Tideway"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
