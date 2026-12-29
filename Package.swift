// swift-tools-version: 5.9
import Foundation
import PackageDescription

let shieldEngineLibDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Core/VerticalShieldEngine/target/aarch64-apple-darwin/release")
    .path

let package = Package(
    name: "VerticalWebKit",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .target(name: "WebKitAudioSPI", cSettings: [.unsafeFlags(["-fobjc-arc"])]),
        .target(
            name: "CVerticalShieldEngine",
            path: "Core/VerticalShieldEngine/c_shim",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "Vertical",
            dependencies: [
                "WebKitAudioSPI",
                "CVerticalShieldEngine",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            exclude: ["defaults.json"],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(shieldEngineLibDir)",
                    "-lvertical_shield_engine"
                ])
            ]
        )
    ]
)
