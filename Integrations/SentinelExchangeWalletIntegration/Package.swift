// swift-tools-version: 5.9
import PackageDescription

/// Optional Exchange-Wallet integration package (`SentinelExchangeWalletIntegration`).
///
/// Build-time isolation invariant:
/// - Depends strictly in ONE direction: `SentinelExchangeWalletIntegration -> NodePocketCore`
///   and `SentinelExchangeWalletIntegration -> CLibSecp256k1` (private static C target).
/// - Root standalone `Package.swift` (`NodePocketCore`, `NodePocketApp`, `VerifyReleaseBroadcastLock`)
///   NEVER depends on, resolves, compiles, or links this package or `CLibSecp256k1`.
let package = Package(
    name: "SentinelExchangeWalletIntegration",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "SentinelExchangeWalletIntegration",
            targets: ["SentinelExchangeWalletIntegration"]
        ),
        .library(
            name: "SentinelExchangeWalletIntegrationUI",
            targets: ["SentinelExchangeWalletIntegrationUI"]
        ),
        .executable(
            name: "SentinelExchangeOptInHost",
            targets: ["SentinelExchangeOptInHost"]
        ),
        .executable(
            name: "SentinelExchangeH5DisposableHost",
            targets: ["SentinelExchangeH5DisposableHost"]
        )
    ],
    dependencies: [
        .package(path: "../..")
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
            name: "SentinelExchangeWalletIntegration",
            dependencies: [
                .product(name: "NodePocketCore", package: "NodePocketBTCB2"),
                "CLibSecp256k1"
            ],
            path: "Sources/SentinelExchangeWalletIntegration"
        ),
        .target(
            name: "SentinelExchangeWalletIntegrationUI",
            dependencies: [
                "SentinelExchangeWalletIntegration",
                .product(name: "NodePocketCore", package: "NodePocketBTCB2")
            ],
            path: "Sources/SentinelExchangeWalletIntegrationUI"
        ),
        .executableTarget(
            name: "SentinelExchangeOptInHost",
            dependencies: [
                "SentinelExchangeWalletIntegration",
                "SentinelExchangeWalletIntegrationUI",
                .product(name: "NodePocketCore", package: "NodePocketBTCB2")
            ],
            path: "Sources/SentinelExchangeOptInHost"
        ),
        .executableTarget(
            name: "SentinelExchangeH5DisposableHost",
            dependencies: [
                "SentinelExchangeWalletIntegration",
                "SentinelExchangeWalletIntegrationUI",
                .product(name: "NodePocketCore", package: "NodePocketBTCB2")
            ],
            path: "Sources/SentinelExchangeH5DisposableHost"
        ),
        .testTarget(
            name: "SentinelExchangeWalletIntegrationTests",
            dependencies: [
                "SentinelExchangeWalletIntegration",
                .product(name: "NodePocketCore", package: "NodePocketBTCB2")
            ],
            path: "Tests/SentinelExchangeWalletIntegrationTests"
        )
    ]
)
