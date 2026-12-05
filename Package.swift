// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KanameCore",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KanameCore", targets: ["KanameCore"])
    ],
    targets: [
        .target(
            name: "KanameCore",
            path: "Kaname/Core/Pure",
            // `Localizable.xcstrings` is the only resource: SwiftPM compiles it into
            // `en.lproj` / `zh-Hans.lproj`, which is what `L10n` reads. The Xcode app and
            // the swiftc fallback compile the same catalog into `Contents/Resources`.
            resources: [.process("Resources")],
            // The pure layer is where the migration ends up, so it is checked first: a new
            // non-`Sendable` decision type fails here long before it can reach a tap
            // callback. Swift 6 language mode + `complete` matches both app build paths.
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "KanameCoreTests",
            dependencies: ["KanameCore"],
            path: "Tests/KanameCoreTests"
        )
    ]
)
