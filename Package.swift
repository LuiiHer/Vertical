// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VerticalWebKit",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .target(name: "WebKitAudioSPI", cSettings: [.unsafeFlags(["-fobjc-arc"])]),
        .executableTarget(
            name: "Vertical",
            dependencies: [
                "WebKitAudioSPI",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            exclude: ["defaults.json"]
        )
    ]
)
