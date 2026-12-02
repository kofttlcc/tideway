// swift-tools-version: 6.0
import PackageDescription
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
        .target(name: "TidewayDaemonCore", dependencies: ["ProcessIdentityBridge"]),
        .target(
            name: "XiliuCore",
            dependencies: ["TidewayDaemonCore", "CurlBridge", "ProcessIdentityBridge"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(name: "XiliuNativeDocument"),
        .target(
            name: "TidewayTUNCore",
            dependencies: ["TidewayDaemonCore", "ProcessIdentityBridge", "NativeListenerBridge", "NativeRouteBridge"],
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation")]
        ),
        .target(
            name: "XiliuNativeTransport",
            dependencies: ["TidewayTUNCore", "XiliuCore", "XiliuNativeDocument", "NativeListenerBridge", "NativeRouteBridge"],
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]
        ),
        .executableTarget(name: "NativeRuntimeAgent", dependencies: ["XiliuNativeTransport"]),
        .executableTarget(name: "NativeTUNHelper", dependencies: ["TidewayTUNCore"]),
        .target(name: "XiliuNativeValidation", dependencies: ["XiliuNativeDocument"]),
        .target(name: "XiliuNativeUI", dependencies: ["XiliuNativeDocument", "XiliuNativeValidation"]),
        .executableTarget(name: "XiliuApp", dependencies: ["XiliuCore", "XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeTransport"]),
        .executableTarget(
            name: "ScriptWorker",
            dependencies: [],
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
        .target(name: "XiliuTestSupport", path: "Tests/XiliuTestSupport"),
        .testTarget(name: "XiliuNativeDocumentTests", dependencies: ["XiliuNativeDocument"]),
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
