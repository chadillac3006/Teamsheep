// swift-tools-version: 5.9
import PackageDescription

// The TeamSpeak connection itself: pure Swift, no UI. A port of PocketTS's `tsproto` module (GPL-3.0).
let package = Package(
    name: "TSProto",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "TSProto", targets: ["TSProto"]),
    ],
    dependencies: [
        // Big numbers for the Ed25519 point maths in the newer handshake (MIT licensed).
        .package(url: "https://github.com/attaswift/BigInt.git", from: "5.3.0"),
    ],
    targets: [
        .target(
            name: "TSProto",
            dependencies: [.product(name: "BigInt", package: "BigInt")]
        ),
        .testTarget(
            name: "TSProtoTests",
            dependencies: ["TSProto"],
            // Values made by WebTS's own library (see PocketTS's tools/make-test-vectors.mts)
            resources: [.copy("webts-vectors.json")]
        ),
    ]
)
