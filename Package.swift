// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NodePocketBTCB2",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "NodePocketCore",
            targets: ["NodePocketCore"]
        ),
        .executable(
            name: "NodePocketApp",
            targets: ["NodePocketApp"]
        ),
        .executable(
            name: "VerifyReleaseBroadcastLock",
            targets: ["VerifyReleaseBroadcastLock"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        .target(
            name: "CLibSecp256k1",
            dependencies: [],
            path: "Sources/CLibSecp256k1",
            exclude: [
                "COPYING",
                "PROVENANCE.txt"
            ],
            sources: [
                "secp256k1_pubkey_parse_only.c",
                "vendor/src/secp256k1.c",
                "vendor/src/precomputed_ecmult.c",
                "vendor/src/precomputed_ecmult_gen.c"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("vendor/include"),
                .headerSearchPath("vendor/src"),
                .define("ECMULT_WINDOW_SIZE", to: "15"),
                .define("COMB_BLOCKS", to: "43"),
                .define("COMB_TEETH", to: "6"),
                .define("SECP256K1_STATIC"),
                .unsafeFlags(["-fvisibility=hidden"])
            ]
        ),
        .target(
            name: "NodePocketCore",
            dependencies: ["CLibSecp256k1"],
            path: "Sources/NodePocketCore"
        ),
        .executableTarget(
            name: "NodePocketApp",
            dependencies: [
                "NodePocketCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/NodePocketApp"
        ),
        .executableTarget(
            name: "VerifyReleaseBroadcastLock",
            dependencies: ["NodePocketCore"],
            path: "scripts/VerifyReleaseBroadcastLock"
        ),
        .testTarget(
            name: "NodePocketCoreTests",
            dependencies: ["NodePocketCore"],
            path: "Tests/NodePocketCoreTests"
        )
    ]
)

