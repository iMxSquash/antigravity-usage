// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AntigravityUsage",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "QuotaKit"),
        .executableTarget(name: "AntigravityUsage", dependencies: ["QuotaKit"]),
        .testTarget(
            name: "QuotaKitTests",
            dependencies: ["QuotaKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
