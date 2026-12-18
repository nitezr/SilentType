// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SilentType",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SilentTypeApp", targets: ["SilentTypeApp"]),
        .executable(name: "silenttype", targets: ["silenttype"]),
    ],
    targets: [
        // Lip reading: mouth tracking, the Core ML networks and the beam search.
        .target(name: "LipReader"),
        // Everything the app and the command-line tool share: settings, vocabulary,
        // history and the text-cleanup engines.
        .target(name: "SilentKit"),
        // The menu bar app. Named SilentTypeApp so it never clashes with the `silenttype`
        // command on case-insensitive disks; the build script names the bundle SilentType.app.
        .executableTarget(name: "SilentTypeApp", dependencies: ["LipReader", "SilentKit"]),
        .executableTarget(name: "silenttype", dependencies: ["SilentKit"]),
        .testTarget(name: "LipReaderTests", dependencies: ["LipReader"]),
        .testTarget(name: "SilentKitTests", dependencies: ["SilentKit"]),
    ]
)
