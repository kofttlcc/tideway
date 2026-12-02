// swift-tools-version: 6.0
import PackageDescription

let releaseSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(["-Osize"], .when(configuration: .release)),
]
let releaseExecutableLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release)),
]

let package = Package(
    name: "Tideway", platforms: [.macOS(.v13)],
    products: [
        .library(name: "TidewayCore", targets: ["TidewayCore"]),
        .library(name: "TidewayTestSupport", targets: ["TidewayTestSupport"]),
        .executable(name: "TidewayApp", targets: ["TidewayApp"]),
        .executable(name: "NativeRuntimeAgent", targets: ["NativeRuntimeAgent"]),
        .executable(name: "NativeTUNHelper", targets: ["NativeTUNHelper"]),
        .executable(name: "ScriptWorker", targets: ["ScriptWorker"]),
    ],
    targets: [
        .target(name: "CurlBridge", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "ProcessIdentityBridge", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("bsm")]),
        .target(name: "NativeListenerBridge", publicHeadersPath: "include"),
        .target(name: "NativeRouteBridge", publicHeadersPath: "include"),
        .target(
            name: "TidewayDaemonCore",
            dependencies: ["ProcessIdentityBridge"],
            swiftSettings: releaseSwiftSettings
        ),
        .target(
            name: "TidewayCore",
            dependencies: ["TidewayDaemonCore", "CurlBridge", "ProcessIdentityBridge"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "TidewayNativeDocument",
            swiftSettings: releaseSwiftSettings
        ),
        .target(
            name: "TidewayTUNCore",
            dependencies: ["TidewayDaemonCore", "ProcessIdentityBridge", "NativeListenerBridge", "NativeRouteBridge"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation")]
        ),
        .target(
            name: "TidewayNativeTransport",
            dependencies: ["TidewayTUNCore", "TidewayCore", "TidewayNativeDocument", "NativeListenerBridge", "NativeRouteBridge"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "NativeRuntimeAgent",
            dependencies: ["TidewayNativeTransport"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: releaseExecutableLinkerSettings
        ),
        .executableTarget(
            name: "NativeTUNHelper",
            dependencies: ["TidewayTUNCore"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: releaseExecutableLinkerSettings
        ),
        .target(
            name: "TidewayNativeValidation",
            dependencies: ["TidewayNativeDocument"],
            swiftSettings: releaseSwiftSettings
        ),
        .target(
            name: "TidewayNativeUI",
            dependencies: ["TidewayNativeDocument", "TidewayNativeValidation"],
            swiftSettings: releaseSwiftSettings
        ),
        .executableTarget(
            name: "TidewayApp",
            dependencies: ["TidewayCore", "TidewayNativeUI", "TidewayNativeDocument", "TidewayNativeTransport"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: releaseExecutableLinkerSettings
        ),
        .executableTarget(
            name: "ScriptWorker",
            dependencies: [],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedFramework("JavaScriptCore")] + releaseExecutableLinkerSettings
        ),
        .target(name: "TidewayTestSupport", path: "Tests/TidewayTestSupport"),
        .testTarget(name: "TidewayNativeDocumentTests", dependencies: ["TidewayNativeDocument", "TidewayTestSupport"]),
        .testTarget(name: "TidewayNativeValidationTests", dependencies: ["TidewayNativeValidation", "TidewayNativeDocument"]),
        .testTarget(name: "TidewayCoreTests", dependencies: ["TidewayCore", "TidewayDaemonCore", "TidewayTestSupport"]),
        .testTarget(name: "TidewayNativeUITests", dependencies: ["TidewayNativeUI", "TidewayNativeDocument", "TidewayNativeValidation", "TidewayTestSupport"]),
        .testTarget(
            name: "TidewayNativeTransportTests",
            dependencies: ["TidewayNativeTransport", "TidewayTUNCore", "TidewayDaemonCore", "TidewayCore", "TidewayNativeDocument", "ProcessIdentityBridge", "NativeRouteBridge", "NativeListenerBridge", "TidewayTestSupport"]
        ),
        .testTarget(
            name: "TidewayAppTests",
            dependencies: ["TidewayApp", "TidewayCore", "TidewayDaemonCore", "TidewayTUNCore", "TidewayNativeUI", "TidewayNativeDocument", "TidewayNativeTransport", "TidewayTestSupport"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
