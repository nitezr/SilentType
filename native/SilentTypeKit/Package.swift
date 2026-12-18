// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SilentTypeKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SilentTypeKit", targets: ["SilentTypeKit"]),
        .executable(name: "silenttype-bench", targets: ["silenttype-bench"]),
        .executable(name: "silenttype-video-bench", targets: ["silenttype-video-bench"]),
    ],
    targets: [
        // Core/ is pure Swift (Foundation only) and builds and tests on Linux.
        // Apple/ is wrapped in #if canImport(CoreML) / canImport(Vision).
        .target(name: "SilentTypeKit", path: "Sources/SilentTypeKit"),
        // Benchmark of the Core ML pipeline against the Python app (macOS only).
        .executableTarget(name: "silenttype-bench", dependencies: ["SilentTypeKit"], path: "Sources/silenttype-bench"),
        // The same with Apple Vision landmarks read from the benchmark videos (macOS only).
        .executableTarget(name: "silenttype-video-bench", dependencies: ["SilentTypeKit"], path: "Sources/silenttype-video-bench"),
        .testTarget(
            name: "SilentTypeKitTests",
            dependencies: ["SilentTypeKit"],
            path: "Tests/SilentTypeKitTests",
            exclude: ["Fixtures"]  // read from the source tree via #filePath
        ),
    ]
)
