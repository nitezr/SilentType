// swift-tools-version:5.10
// SilentType for Mac: the menu-bar app. Build the .app with native/scripts/build-app.sh.
//
// Swift 5 language mode on a Swift 6 toolchain: the code is written to be actor-clean (UI on
// @MainActor, capture and model work on their own queues) but AppKit/AVFoundation callbacks would
// need many Sendable annotations to pass Swift 6's strict checking, for no runtime gain.
import PackageDescription

var appLinkerSettings: [LinkerSetting] = [
    .linkedFramework("AppKit"),
    .linkedFramework("AVFoundation"),
    .linkedFramework("Carbon"),
    .linkedFramework("CoreMedia"),
    .linkedFramework("CoreVideo"),
    .linkedFramework("Security"),
    .linkedFramework("ServiceManagement"),
]
#if compiler(>=6.2)
// Xcode 26 SDK: FoundationModels (Apple Intelligence cleanup) exists only on macOS 26, so weak-link
// it or the app won't launch on macOS 14 and 15. build-app.sh checks the load command.
// VERIFY: that ld honours -weak_framework alongside Swift's autolink entry for the same framework.
appLinkerSettings.append(.unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"]))
#endif

let package = Package(
    name: "SilentTypeApp",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SilentType", targets: ["SilentType"]),
    ],
    dependencies: [
        .package(path: "../SilentTypeKit"),
    ],
    targets: [
        // Pure Swift (Foundation only, no AppKit): push-to-talk timing, cleanup rules and prompts,
        // clip checks, pixel helpers, history records. Unit-tested against the Python functions.
        .target(
            name: "SilentTypeAppCore",
            path: "Sources/SilentTypeAppCore"
        ),
        .executableTarget(
            name: "SilentType",
            dependencies: [
                "SilentTypeAppCore",
                .product(name: "SilentTypeKit", package: "SilentTypeKit"),
            ],
            path: "Sources/SilentType",
            linkerSettings: appLinkerSettings
        ),
        .testTarget(
            name: "SilentTypeAppCoreTests",
            dependencies: ["SilentTypeAppCore"],
            path: "Tests/SilentTypeAppCoreTests"
        ),
    ]
)
