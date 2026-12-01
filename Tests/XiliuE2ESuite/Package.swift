// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XiliuE2ESuite",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(name: "Xiliu", path: "../.."),
    ],
    targets: [
        .target(
            name: "E2EHarness",
            dependencies: [
                .product(name: "XiliuCore", package: "Xiliu"),
                .product(name: "XiliuTestSupport", package: "Xiliu"),
            ]
        ),
        .testTarget(
            name: "XiliuE2ESuiteTests",
            dependencies: [
                "E2EHarness",
                .product(name: "XiliuCore", package: "Xiliu"),
                .product(name: "XiliuTestSupport", package: "Xiliu"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
