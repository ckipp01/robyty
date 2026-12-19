// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Robyty",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RobytyCore"),
        .executableTarget(
            name: "Robyty",
            dependencies: ["RobytyCore"]
        ),
        .executableTarget(
            name: "RobytyTestRunner",
            dependencies: ["RobytyCore"],
            path: "Tests/RobytyTests"
        ),
        // Local-only end-to-end UI tests (scripts/ui-test.sh). Needs
        // Accessibility permission, so CI only compiles it.
        .executableTarget(
            name: "RobytyUITests",
            path: "Tests/RobytyUITests"
        )
    ]
)
