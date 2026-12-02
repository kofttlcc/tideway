// swift-tools-version: 6.0
import PackageDescription

let releaseSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(["-Osize"], .when(configuration: .release)),
]
let releaseExecutableLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(["-Wl,-dead_strip"], .when(configuration: .release)),
]

let package = Package(
    name: "Xiliu", platforms: [.macOS(.v13)],
    products: [
        .library(name: "XiliuCore", targets: ["XiliuCore"]),
        .library(name: "XiliuTestSupport", targets: ["XiliuTestSupport"]),
        .executable(name: "XiliuApp", targets: ["XiliuApp"]),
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
            name: "XiliuCore",
            dependencies: ["TidewayDaemonCore", "CurlBridge", "ProcessIdentityBridge"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "XiliuNativeDocument",
            swiftSettings: releaseSwiftSettings
        ),
        .target(
            name: "TidewayTUNCore",
            dependencies: ["TidewayDaemonCore", "ProcessIdentityBridge", "NativeListenerBridge", "NativeRouteBridge"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation")]
        ),
        .target(
            name: "XiliuNativeTransport",
            dependencies: ["TidewayTUNCore", "XiliuCore", "XiliuNativeDocument", "NativeListenerBridge", "NativeRouteBridge"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "NativeRuntimeAgent",
            dependencies: ["XiliuNativeTransport"],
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
            name: "XiliuNativeValidation",
            dependencies: ["XiliuNativeDocument"],
            swiftSettings: releaseSwiftSettings
        ),
        .target(
            name: "XiliuNativeUI",
            dependencies: ["XiliuNativeDocument", "XiliuNativeValidation"],
            swiftSettings: releaseSwiftSettings
        ),
        .executableTarget(
            name: "XiliuApp",
            dependencies: ["XiliuCore", "XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeTransport"],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: releaseExecutableLinkerSettings
        ),
        .executableTarget(
            name: "ScriptWorker",
            dependencies: [],
            swiftSettings: releaseSwiftSettings,
            linkerSettings: [.linkedFramework("JavaScriptCore")] + releaseExecutableLinkerSettings
        ),
        .target(name: "XiliuTestSupport", path: "Tests/XiliuTestSupport"),
        .testTarget(name: "XiliuNativeDocumentTests", dependencies: ["XiliuNativeDocument", "XiliuTestSupport"]),
        .testTarget(name: "XiliuNativeValidationTests", dependencies: ["XiliuNativeValidation", "XiliuNativeDocument"]),
        .testTarget(name: "XiliuCoreTests", dependencies: ["XiliuCore", "TidewayDaemonCore", "XiliuTestSupport"]),
        .testTarget(name: "XiliuNativeUITests", dependencies: ["XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeValidation", "XiliuTestSupport"]),
        .testTarget(
            name: "XiliuNativeTransportTests",
            dependencies: ["XiliuNativeTransport", "TidewayTUNCore", "TidewayDaemonCore", "XiliuCore", "XiliuNativeDocument", "ProcessIdentityBridge", "NativeRouteBridge", "NativeListenerBridge", "XiliuTestSupport"]
        ),
        .testTarget(
            name: "XiliuAppTests",
            dependencies: ["XiliuApp", "XiliuCore", "TidewayDaemonCore", "TidewayTUNCore", "XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeTransport", "XiliuTestSupport"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
