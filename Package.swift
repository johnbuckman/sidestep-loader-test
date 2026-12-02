// swift-tools-version:5.9
// SideStepPayloadKit: lets an app installed by SideStep update its own native code.
// It downloads a payload dylib, checks the author's Ed25519 signature, signs it on the
// phone with the user's key (which SideStep writes into the app), and loads it.
// Design: docs/PAYLOAD-UPDATES.md in github.com/johnbuckman/SideStep.
import PackageDescription

let package = Package(
    name: "SideStepPayloadKit",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "SideStepPayloadKit", targets: ["SideStepPayloadKit"]),
        // Author side, for CI: make a key pair, sign payload.json.
        .executable(name: "payload-sign", targets: ["payload-sign"]),
    ],
    dependencies: [
        // Same OpenSSL build SideStep uses.
        .package(url: "https://github.com/krzyzanowskim/OpenSSL", exact: "3.6.2000"),
    ],
    targets: [
        // payload.json format + Ed25519 check (CryptoKit only).
        .target(name: "PayloadManifest", path: "Sources/PayloadManifest"),
        // zsign (subset of SideStep's Dependencies/zsign) + a small C bridge.
        .target(
            name: "SSTSigner",
            dependencies: [.product(name: "OpenSSL", package: "OpenSSL")],
            path: "Sources/SSTSigner",
            exclude: ["zsign/LICENSE"],
            cxxSettings: [.headerSearchPath("zsign"), .headerSearchPath("zsign/common")]
        ),
        .target(
            name: "SideStepPayloadKit",
            dependencies: ["PayloadManifest", "SSTSigner"],
            path: "Sources/SideStepPayloadKit"
        ),
        .executableTarget(name: "payload-sign", dependencies: ["PayloadManifest"], path: "Sources/payload-sign"),
        .testTarget(
            name: "SideStepPayloadKitTests",
            dependencies: ["PayloadManifest"],
            path: "tests/SideStepPayloadKitTests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
