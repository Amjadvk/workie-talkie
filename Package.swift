// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WorkieTalkie",
    platforms: [.macOS(.v13)],
    dependencies: [
        // In-app updates served from QStore's own appcast. Nothing to do with
        // Apple's App Store and no developer account involved.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        .executableTarget(
            name: "WorkieTalkie",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/WorkieTalkie",
            linkerSettings: [
                // SwiftPM does not know this binary ends up inside a .app, so it
                // has to be told where to find embedded frameworks at run time.
                // Without this the app dies at launch on a missing dylib.
                .unsafeFlags(["-Xlinker", "-rpath",
                              "-Xlinker", "@executable_path/../Frameworks"])
            ]
        )
    ]
)
