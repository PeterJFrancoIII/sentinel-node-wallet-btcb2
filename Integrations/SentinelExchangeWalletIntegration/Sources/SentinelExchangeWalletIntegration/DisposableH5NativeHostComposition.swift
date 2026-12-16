import Foundation
import Security
import NodePocketCore

/// Exact displayed challenge-bound operator consent snapshot (`INT-04XW` W1).
/// Replaces generic `Bool` preapproval: binds the operator's approval strictly to the exact
/// challenge fields and reconstructed canonical signing message displayed in the UI.
/// If the live challenge fetched during proof execution differs in ANY field, admission fails closed.
public struct DisplayedChallengeConsentSnapshot: Sendable, Equatable {
    public let pairingId: String
    public let requestId: String
    public let nonce: String
    public let walletAddress: String
    public let expectedOrigin: String
    public let canonicalSigningMessage: String
    public let challengeExpiresAtMs: Int64
    public let displayedAtMs: Int64

    public init(
        pairingId: String,
        requestId: String,
        nonce: String,
        walletAddress: String,
        expectedOrigin: String,
        canonicalSigningMessage: String,
        challengeExpiresAtMs: Int64,
        displayedAtMs: Int64
    ) {
        self.pairingId = pairingId
        self.requestId = requestId
        self.nonce = nonce
        self.walletAddress = walletAddress
        self.expectedOrigin = expectedOrigin
        self.canonicalSigningMessage = canonicalSigningMessage
        self.challengeExpiresAtMs = challengeExpiresAtMs
        self.displayedAtMs = displayedAtMs
    }

    public static func fromDisplayedChallenge(
        _ challenge: WalletLinkChallenge,
        serverSigningMessage: String? = nil,
        displayedAtMs: Int64
    ) throws -> DisplayedChallengeConsentSnapshot {
        let exactMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(serverSigningMessage, against: challenge)
        return DisplayedChallengeConsentSnapshot(
            pairingId: challenge.pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce,
            walletAddress: challenge.walletAddress,
            expectedOrigin: challenge.origin,
            canonicalSigningMessage: exactMsg,
            challengeExpiresAtMs: challenge.expiresAtMs,
            displayedAtMs: displayedAtMs
        )
    }
}

/// Sanitized, manifest-pinned H5 qualification context (`INT-04XW` W1).
/// Contains ONLY non-secret public anchors, loopback origin, pinned test CA DER, and disposable identifiers.
public struct H5SanitizedManifestContext: Sendable, Equatable {
    public let attemptId: String
    public let trustedHTTPSOrigin: String
    public let pinnedTestCADER: Data
    public let btcb2CheckpointHeight: Int
    public let btcb2ChainInstanceId: String
    public let btcChainInstanceId: String
    public let disposableOperatorUsername: String
    public let disposableWalletName: String
    public let disposableWalletAddress: String
    public let localKnotsRPCHost: String
    public let localKnotsRPCPort: Int

    public init(
        attemptId: String,
        trustedHTTPSOrigin: String,
        pinnedTestCADER: Data,
        btcb2CheckpointHeight: Int,
        btcb2ChainInstanceId: String,
        btcChainInstanceId: String,
        disposableOperatorUsername: String,
        disposableWalletName: String,
        disposableWalletAddress: String,
        localKnotsRPCHost: String = "127.0.0.1",
        localKnotsRPCPort: Int
    ) throws {
        guard !attemptId.isEmpty else {
            throw WalletLinkError.invalidChallengeField("H5 attemptId must be non-empty.")
        }
        guard !pinnedTestCADER.isEmpty else {
            throw WalletLinkError.insecureTransport("H5 manifest must supply explicit pinned test CA DER bytes.")
        }
        guard btcb2CheckpointHeight > 0 else {
            throw WalletLinkError.invalidChallengeField("btcb2CheckpointHeight must be > 0.")
        }
        guard WalletLinkConstants.isValidChainInstanceId(btcb2ChainInstanceId),
              WalletLinkConstants.isValidChainInstanceId(btcChainInstanceId),
              btcb2ChainInstanceId != btcChainInstanceId else {
            throw WalletLinkError.chainInstanceMismatch(expected: "distinct 64-hex non-genesis BTCB2/BTC anchors", actual: "\(btcb2ChainInstanceId) vs \(btcChainInstanceId)")
        }
        guard localKnotsRPCHost == "127.0.0.1" else {
            throw WalletLinkError.insecureTransport("Disposable H5 Knots RPC must remain strictly loopback 127.0.0.1.")
        }
        guard localKnotsRPCPort > 0 && localKnotsRPCPort <= 65535 else {
            throw WalletLinkError.invalidChallengeField("Invalid localKnotsRPCPort.")
        }
        self.attemptId = attemptId
        self.trustedHTTPSOrigin = trustedHTTPSOrigin
        self.pinnedTestCADER = pinnedTestCADER
        self.btcb2CheckpointHeight = btcb2CheckpointHeight
        self.btcb2ChainInstanceId = btcb2ChainInstanceId
        self.btcChainInstanceId = btcChainInstanceId
        self.disposableOperatorUsername = disposableOperatorUsername
        self.disposableWalletName = disposableWalletName
        self.disposableWalletAddress = disposableWalletAddress
        self.localKnotsRPCHost = localKnotsRPCHost
        self.localKnotsRPCPort = localKnotsRPCPort
    }
}

/// Minimal separate disposable H5 native test-host composition (`INT-04XW` W1).
///
/// Composes ONLY existing real core & integration components with zero duplicate custody/auth:
/// - Real `NodePocketCore.WalletAuthCoordinator(dataDirectory: disposableDataDirectory)`
/// - Real `CoreWalletAuthSessionProvider(coordinator:)` + real `SystemDeviceOwnerProofAuthorizer()`
/// - Real `WalletLinkPairingStore` (protected credential vault in disposable directory)
/// - Real `BitcoinRPCClient(..., isBroadcastRestricted: true)` (strictly non-spending/broadcast-locked)
/// - Real `WalletLinkClient` pinned strictly to the manifest HTTPS origin + test CA DER
/// - Real `SentinelExchangeOptInHostCoordinator` (pairing/status/proof/preview/revoke)
///
/// NOTE: Construction does NOT launch any node, network request, or proof signing.
/// Live execution remains strictly gated behind recorded H3 PASS + explicit Architect H5 release.
public final class H5DisposableNativeTestHostComposition: @unchecked Sendable {
    public let manifest: H5SanitizedManifestContext
    public let authCoordinator: WalletAuthCoordinator
    public let sessionProvider: CoreWalletAuthSessionProvider
    public let pairingStore: WalletLinkPairingStore
    public let rpcClient: BitcoinRPCClient
    public let exchangeClient: WalletLinkClient
    public let proofService: WalletOwnershipProofService
    public let hostCoordinator: SentinelExchangeOptInHostCoordinator

    public init(
        manifest: H5SanitizedManifestContext,
        disposableDataDirectory: URL,
        disposableRPCUser: String,
        disposableRPCPassword: String,
        customExchangeURLSession: URLSession? = nil,
        customRPCURLSession: URLSession? = nil
    ) throws {
        self.manifest = manifest
        // 1. Existing real WalletAuthCoordinator in isolated disposable directory (zero production data touch)
        self.authCoordinator = WalletAuthCoordinator(dataDirectory: disposableDataDirectory.appendingPathComponent("auth"))
        self.sessionProvider = CoreWalletAuthSessionProvider(coordinator: authCoordinator)

        // 2. Existing protected WalletLinkPairingStore in isolated disposable directory
        self.pairingStore = try WalletLinkPairingStore(
            storageDirectory: disposableDataDirectory.appendingPathComponent("wallet_link_store")
        )

        // 3. Restricted loopback-only BitcoinRPCClient (isBroadcastRestricted == true always)
        self.rpcClient = BitcoinRPCClient(
            host: manifest.localKnotsRPCHost,
            port: manifest.localKnotsRPCPort,
            user: disposableRPCUser,
            password: disposableRPCPassword,
            urlSession: customRPCURLSession,
            isBroadcastRestricted: true
        )

        // 4. Manifest-pinned HTTPS WalletLinkClient with explicit pinned test CA SecCertificate (zero insecure TLS bypass)
        var anchors: [SecCertificate] = []
        if let cert = SecCertificateCreateWithData(nil, manifest.pinnedTestCADER as CFData) {
            anchors.append(cert)
        } else if customExchangeURLSession == nil {
            throw WalletLinkError.insecureTransport("H5 manifest pinnedTestCADER is not a valid DER X.509 certificate.")
        }
        self.exchangeClient = try WalletLinkClient(
            trustedOrigins: [manifest.trustedHTTPSOrigin],
            trustedAnchorCertificates: anchors,
            urlSession: customExchangeURLSession
        )

        // 5. Real WalletOwnershipProofService (real SystemDeviceOwnerProofAuthorizer + real CoreWalletAuthSessionProvider + real wall clock)
        let checkpoint = try WalletLinkChainCheckpoint(
            checkpointHeight: manifest.btcb2CheckpointHeight,
            chainInstanceId: manifest.btcb2ChainInstanceId
        )
        self.proofService = WalletOwnershipProofService(
            rpcClient: rpcClient,
            checkpoint: checkpoint,
            sessionProvider: sessionProvider
        )

        // 6. Real typed coordinator wiring pairing/status/proof/preview/revoke
        self.hostCoordinator = SentinelExchangeOptInHostCoordinator(
            trustedOrigin: manifest.trustedHTTPSOrigin,
            ownerUsername: manifest.disposableOperatorUsername,
            walletName: manifest.disposableWalletName,
            selectedAddress: manifest.disposableWalletAddress,
            checkpointHeight: manifest.btcb2CheckpointHeight,
            btcb2ChainInstanceId: manifest.btcb2ChainInstanceId,
            client: exchangeClient,
            pairingStore: pairingStore,
            proofService: proofService,
            sessionProvider: sessionProvider
        )
    }
}
