import Foundation
import Security
import CryptoKit
import NodePocketCore

/// Exact displayed challenge-bound operator consent snapshot (`INT-04XW` W1).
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

/// Sanitized, manifest-pinned H5 qualification context (`INT-04YW` W1).
public struct H5SanitizedManifestContext: Sendable, Equatable {
    public static let requiredHTTPSOrigin = "https://localhost:18443"
    public static let requiredManifestId = "int03r-dual-ledger-regtest-manifest-v1"
    public static let requiredKnotsSubversion = "/Satoshi:29.4.3/Knots:20260508/"
    public static let requiredCoreSubversion = "/Satoshi:30.5.0/"
    public static let exchangeReservedPorts: ClosedRange<Int> = 28643...28646

    public let architectH5ReleaseMsgId: String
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
        architectH5ReleaseMsgId: String = "",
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
        guard trustedHTTPSOrigin == Self.requiredHTTPSOrigin else {
            throw WalletLinkError.untrustedOrigin("H5 manifest origin must equal exact '\(Self.requiredHTTPSOrigin)' (got '\(trustedHTTPSOrigin)').")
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
        guard localKnotsRPCPort > 0 && localKnotsRPCPort <= 65535 && !Self.exchangeReservedPorts.contains(localKnotsRPCPort) else {
            throw WalletLinkError.invalidChallengeField("Wallet H5 RPC port must be valid and disjoint from Exchange observer ports 28643-28646.")
        }
        self.architectH5ReleaseMsgId = architectH5ReleaseMsgId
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

/// Strict loader for Exchange's sanitized H5 harness manifest (`int03r-dual-ledger-regtest-manifest-v1`)
/// and independently communicated manifest + CA DER SHA-256 digests (`INT-04YW` W1).
public enum H5ExchangeSanitizedManifestLoader {
    public static func loadAndVerify(
        architectH5ReleaseMsgId: String,
        expectedAttemptId: String,
        manifestURL: URL,
        expectedManifestSHA256Hex: String,
        caDERURL: URL,
        expectedCADERSHA256Hex: String,
        disposableOperatorUsername: String,
        disposableWalletName: String,
        disposableWalletAddress: String,
        localKnotsRPCPort: Int
    ) throws -> H5SanitizedManifestContext {
        guard architectH5ReleaseMsgId.hasPrefix("MSG:") && architectH5ReleaseMsgId.count > 8 else {
            throw WalletLinkError.unauthenticated("Recorded Architect H5 release message ID (MSG:...) is required before launch.")
        }
        let rawManifest = try Data(contentsOf: manifestURL)
        let actualManifestSHA = SHA256.hash(data: rawManifest).map { String(format: "%02x", $0) }.joined()
        guard actualManifestSHA == expectedManifestSHA256Hex.lowercased() else {
            throw WalletLinkError.staleAuthorityRejected("H5 manifest SHA-256 mismatch: expected \(expectedManifestSHA256Hex.lowercased()), got \(actualManifestSHA).")
        }
        let rawCADER = try Data(contentsOf: caDERURL)
        let actualCASHA = SHA256.hash(data: rawCADER).map { String(format: "%02x", $0) }.joined()
        guard actualCASHA == expectedCADERSHA256Hex.lowercased() else {
            throw WalletLinkError.insecureTransport("H5 pinned CA DER SHA-256 mismatch: expected \(expectedCADERSHA256Hex.lowercased()), got \(actualCASHA).")
        }
        guard SecCertificateCreateWithData(nil, rawCADER as CFData) != nil else {
            throw WalletLinkError.insecureTransport("H5 pinned CA file is not a valid DER X.509 certificate.")
        }

        let ast = try TradePreviewCanonicalJSON.parseStrict(from: rawManifest)
        guard case .object(let rootMembers) = ast else {
            throw WalletLinkError.malformedSchema("H5 manifest root must be a JSON object.")
        }
        let root = Dictionary(uniqueKeysWithValues: rootMembers.map { ($0.key, $0.value) })

        func reqStr(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> String {
            guard case .string(let s) = dict[key] else { throw WalletLinkError.malformedSchema("Missing string '\(key)' in H5 manifest.") }
            return s
        }
        func reqBool(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> Bool {
            guard case .bool(let b) = dict[key] else { throw WalletLinkError.malformedSchema("Missing bool '\(key)' in H5 manifest.") }
            return b
        }
        func reqInt(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> Int {
            guard case .integer(let n) = dict[key] else { throw WalletLinkError.malformedSchema("Missing integer '\(key)' in H5 manifest.") }
            return Int(n)
        }
        func reqObj(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> [String: TradePreviewCanonicalJSON.Value] {
            guard case .object(let m) = dict[key] else { throw WalletLinkError.malformedSchema("Missing object '\(key)' in H5 manifest.") }
            return Dictionary(uniqueKeysWithValues: m.map { ($0.key, $0.value) })
        }

        guard try reqStr(root, "manifest_id") == H5SanitizedManifestContext.requiredManifestId,
              try reqStr(root, "attempt_id") == expectedAttemptId,
              try reqStr(root, "scope") == "REGTEST_FIXTURE_ONLY",
              try reqBool(root, "authoritative") == false,
              try reqBool(root, "proof_profile_ratified") == false,
              try reqBool(root, "trading_enabled") == false,
              try reqBool(root, "distinct_checkpoints_verified") == true else {
            throw WalletLinkError.staleAuthorityRejected("H5 manifest mandatory scope/attempt/authority gates failed.")
        }
        let origin = try reqStr(root, "exchange_origin")
        let ledgers = try reqObj(root, "ledgers")
        let btcb2 = try reqObj(ledgers, "BTCB2")
        let btc = try reqObj(ledgers, "BTC")

        guard try reqStr(btcb2, "chain_id") == "BTCB2",
              try reqStr(btcb2, "network") == "regtest",
              try reqStr(btcb2, "observer_subversion") == H5SanitizedManifestContext.requiredKnotsSubversion,
              try reqBool(btcb2, "observer_verified_via_rpc") == true else {
            throw WalletLinkError.chainMismatch(expected: "BTCB2 regtest Knots 29.4.3", actual: "invalid ledgers.BTCB2")
        }
        guard try reqStr(btc, "chain_id") == "BTC",
              try reqStr(btc, "network") == "regtest",
              try reqStr(btc, "observer_subversion") == H5SanitizedManifestContext.requiredCoreSubversion,
              try reqBool(btc, "distinct_bitcoin_core_binary") == true,
              try reqBool(btc, "observer_verified_via_rpc") == true else {
            throw WalletLinkError.chainMismatch(expected: "BTC regtest Core 30.5.0", actual: "invalid ledgers.BTC")
        }

        let btcb2Height = try reqInt(btcb2, "checkpoint_height")
        let btcb2Hash = try reqStr(btcb2, "chain_instance_id")
        let btcHash = try reqStr(btc, "chain_instance_id")

        return try H5SanitizedManifestContext(
            architectH5ReleaseMsgId: architectH5ReleaseMsgId,
            attemptId: expectedAttemptId,
            trustedHTTPSOrigin: origin,
            pinnedTestCADER: rawCADER,
            btcb2CheckpointHeight: btcb2Height,
            btcb2ChainInstanceId: btcb2Hash,
            btcChainInstanceId: btcHash,
            disposableOperatorUsername: disposableOperatorUsername,
            disposableWalletName: disposableWalletName,
            disposableWalletAddress: disposableWalletAddress,
            localKnotsRPCPort: localKnotsRPCPort
        )
    }
}

/// Minimal separate disposable H5 native test-host composition (`INT-04YW` W1).
/// Public initializer NEVER accepts arbitrary custom `URLSession`s and ALWAYS requires a valid DER X.509 CA certificate.
public final class H5DisposableNativeTestHostComposition: @unchecked Sendable {
    public let manifest: H5SanitizedManifestContext
    public let authCoordinator: WalletAuthCoordinator
    public let sessionProvider: CoreWalletAuthSessionProvider
    public let pairingStore: WalletLinkPairingStore
    public let rpcClient: BitcoinRPCClient
    public let exchangeClient: WalletLinkClient
    public let proofService: WalletOwnershipProofService
    public let hostCoordinator: SentinelExchangeOptInHostCoordinator

    /// Production H5 disposable composition initializer: strictly validates DER X.509 CA certificate
    /// and forbids arbitrary custom `URLSession` injection.
    public convenience init(
        manifest: H5SanitizedManifestContext,
        disposableDataDirectory: URL,
        disposableRPCUser: String,
        disposableRPCPassword: String
    ) throws {
        try self.init(
            manifest: manifest,
            disposableDataDirectory: disposableDataDirectory,
            disposableRPCUser: disposableRPCUser,
            disposableRPCPassword: disposableRPCPassword,
            customExchangeURLSession: nil,
            customRPCURLSession: nil
        )
    }

    /// Internal test-only initializer for deterministic mock transport verification (`@testable import`).
    internal init(
        manifest: H5SanitizedManifestContext,
        disposableDataDirectory: URL,
        disposableRPCUser: String,
        disposableRPCPassword: String,
        customExchangeURLSession: URLSession?,
        customRPCURLSession: URLSession?
    ) throws {
        guard let anchorCert = SecCertificateCreateWithData(nil, manifest.pinnedTestCADER as CFData) else {
            throw WalletLinkError.insecureTransport("H5 manifest pinnedTestCADER is not a valid DER X.509 certificate.")
        }
        self.manifest = manifest
        self.authCoordinator = WalletAuthCoordinator(dataDirectory: disposableDataDirectory.appendingPathComponent("auth"))
        self.sessionProvider = CoreWalletAuthSessionProvider(coordinator: authCoordinator)
        self.pairingStore = try WalletLinkPairingStore(
            storageDirectory: disposableDataDirectory.appendingPathComponent("wallet_link_store")
        )
        self.rpcClient = BitcoinRPCClient(
            host: manifest.localKnotsRPCHost,
            port: manifest.localKnotsRPCPort,
            user: disposableRPCUser,
            password: disposableRPCPassword,
            urlSession: customRPCURLSession,
            isBroadcastRestricted: true
        )
        self.exchangeClient = try WalletLinkClient(
            trustedOrigins: [manifest.trustedHTTPSOrigin],
            trustedAnchorCertificates: [anchorCert],
            urlSession: customExchangeURLSession
        )
        let checkpoint = try WalletLinkChainCheckpoint(
            checkpointHeight: manifest.btcb2CheckpointHeight,
            chainInstanceId: manifest.btcb2ChainInstanceId
        )
        self.proofService = WalletOwnershipProofService(
            rpcClient: rpcClient,
            checkpoint: checkpoint,
            sessionProvider: sessionProvider
        )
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
