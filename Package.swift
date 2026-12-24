// swift-tools-version:5.10
// SwiftPM manifest for the platform-independent SmartCodeKit (core, providers,
// Smart Engine, agents). Lets you run `swift test` on macOS without the iOS app.
// The iOS app itself is generated from project.yml (XcodeGen).
import PackageDescription

let package = Package(
    name: "SmartCodeKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SmartCodeKit", targets: ["SmartCodeKit"]),
    ],
    targets: [
        .target(
            name: "SmartCodeKit",
            path: ".",
            exclude: ["App", "AppleIntegration", "Authentication/iOS", "Backend", "Chat", "DesignSystem", "Documentation", "Integrations", "Memory", "Plugins", "Projects", "Resources", "Security", "Settings", "Storage", "Tests", "Tools", "UITests", "Workers", "build"],
            sources: ["Core", "Networking", "Providers", "SmartEngine", "Agents", "Authentication/OAuth", "Connectors", "DynamicUI", "Research", "Scene3D"],
            // Plain text for tests only; the app gets the encrypted file (see project.yml).
            resources: [.copy("Protected/rules.json")]
        ),
        .testTarget(
            name: "SmartCodeKitTests",
            dependencies: ["SmartCodeKit"],
            path: "Tests/SmartCodeKitTests"
        ),
    ]
)
