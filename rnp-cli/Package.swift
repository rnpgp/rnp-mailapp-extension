// swift-tools-version: 5.9
//
//  rnp-cli — standalone SwiftPM package for the `rnp` macOS CLI.
//  Lives in its own subdirectory so it doesn't collide with the
//  Xcode project (`MailApp/RnpMail.xcodeproj`) at the repo root.
//
//  Build:   `cd rnp-cli && swift build -c release`
//  Run:     `.build/release/rnp --help`
//  Install: `cp .build/release/rnp /usr/local/bin/rnp`
//

import PackageDescription

let package = Package(
    name: "rnp-cli",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "rnp", targets: ["rnp-cli"]),
    ],
    dependencies: [
        // swift-librnp exposes MailSecurityEngine, Librnp, KeyringStore.
        // The CLI shares the same engine as the GUI app — one source
        // of truth for OpenPGP behavior.
        //
        // Pinned to branch `main` rather than a release tag because the
        // v0.4.0 tag predates the binaryTarget checksum update: its
        // manifest still points at the v0.1.0 framework asset, which
        // was built from librnp 0.18.1. The v0.4.0 release asset
        // (librnp 0.19.0-rc.1) is only referenced by the manifest on
        // main (rnpgp/swift-librnp commit a76bf05). Package.resolved
        // pins the exact resolved revision, so builds stay
        // reproducible. Return to a `from:` version pin once a
        // swift-librnp tag carries the 0.19.0 asset reference.
        .package(url: "https://github.com/rnpgp/swift-librnp.git", branch: "main"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        .executableTarget(
            name: "rnp-cli",
            dependencies: [
                .product(name: "MailSecurityEngine", package: "swift-librnp"),
                .product(name: "Librnp", package: "swift-librnp"),
                .product(name: "KeyringStore", package: "swift-librnp"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/rnp-cli"
        ),
    ]
)
