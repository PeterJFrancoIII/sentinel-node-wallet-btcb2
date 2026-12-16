import Foundation
import NodePocketCore

/// Explicit, request-bound, time-bounded local operator consent for a single non-spending ownership proof (`INT-04TW` W1).
/// Must match the exact validated challenge, trusted origin, wallet/account, and reconstructed canonical signing message.
public struct OwnershipProofConsent: Sendable, Equatable {
    public let pairingId: String
    public let requestId: String
    public let nonce: String
    public let address: String
    public let expectedOrigin: String
    public let ownerUsername: String
    public let walletName: String
    public let canonicalSigningMessage: String
    public let approvedAtMs: Int64
    public let expiresAtMs: Int64
    public let operatorConfirmedNonSpending: Bool

    public init(
        pairingId: String,
        requestId: String,
        nonce: String,
        address: String,
        expectedOrigin: String,
        ownerUsername: String,
        walletName: String,
        canonicalSigningMessage: String,
        approvedAtMs: Int64,
        expiresAtMs: Int64,
        operatorConfirmedNonSpending: Bool
    ) {
        self.pairingId = pairingId
        self.requestId = requestId
        self.nonce = nonce
        self.address = address
        self.expectedOrigin = expectedOrigin
        self.ownerUsername = ownerUsername
        self.walletName = walletName
        self.canonicalSigningMessage = canonicalSigningMessage
        self.approvedAtMs = approvedAtMs
        self.expiresAtMs = expiresAtMs
        self.operatorConfirmedNonSpending = operatorConfirmedNonSpending
    }
}

/// Narrow local operator authorization contract for non-spending ownership proofs.
/// Production `WalletOwnershipProofService.init(...)` ALWAYS binds `SystemDeviceOwnerProofAuthorizer`;
/// no `nil` or externally supplied permissive callback is accepted in production.
public protocol WalletOwnershipProofAuthorizer: Sendable {
    func authorizeOwnershipProof(consent: OwnershipProofConsent) async throws -> Bool
}

/// Production macOS device-owner authorizer backed by `NodePocketCore.KeychainHelper.shared.authenticateUserPresence`.
public struct SystemDeviceOwnerProofAuthorizer: WalletOwnershipProofAuthorizer {
    public init() {}

    public func authorizeOwnershipProof(consent: OwnershipProofConsent) async throws -> Bool {
        let reason = "Approve non-spending ownership proof for \(consent.expectedOrigin) (\(consent.requestId))"
        return try await KeychainHelper.shared.authenticateUserPresence(reason: reason)
    }
}

/// Output of a non-spending local BIP-322 simple P2WPKH ownership proof generation.
public struct WalletOwnershipProofArtifact: Sendable, Equatable {
    public let pairingId: String
    public let requestId: String
    public let address: String
    public let sigScheme: String
    public let canonicalJSON: String
    public let domainSeparatedMessage: String
    public let proofBase64: String
    public let verifiedByLocalNode: Bool
    public let verificationStatus: WalletLinkVerificationStatus

    public init(
        pairingId: String,
        requestId: String,
        address: String,
        sigScheme: String,
        canonicalJSON: String,
        domainSeparatedMessage: String,
        proofBase64: String,
        verifiedByLocalNode: Bool,
        verificationStatus: WalletLinkVerificationStatus
    ) {
        self.pairingId = pairingId
        self.requestId = requestId
        self.address = address
        self.sigScheme = sigScheme
        self.canonicalJSON = canonicalJSON
        self.domainSeparatedMessage = domainSeparatedMessage
        self.proofBase64 = proofBase64
        self.verifiedByLocalNode = verifiedByLocalNode
        self.verificationStatus = verificationStatus
    }
}

/// Fail-closed non-spending ownership proof generator using the pinned local Bitcoin Knots daemon.
/// Never exports private keys, never exposes arbitrary-digest signing, never invokes broadcast/spend RPCs,
/// and enforces strict challenge validation, request-bound consent, real local operator authorization,
/// wallet ownership, regtest chain/instance anchor, P2WPKH address checks, and cancellation-independent relock.
public final class WalletOwnershipProofService: @unchecked Sendable {
    private let rpcClient: BitcoinRPCClient
    private let expectedNetwork: BTCB2Network
    private let expectedGenesisHash: String
    private let checkpoint: WalletLinkChainCheckpoint
    private let proofProfileRatified: Bool
    private let authorizer: any WalletOwnershipProofAuthorizer

    /// Production initializer: always enforces `SystemDeviceOwnerProofAuthorizer` (zero nil/permissive bypass).
    public convenience init(
        rpcClient: BitcoinRPCClient,
        checkpoint: WalletLinkChainCheckpoint,
        expectedNetwork: BTCB2Network = .regtest,
        expectedGenesisHash: String = WalletLinkConstants.canonicalRegtestGenesisHash,
        proofProfileRatified: Bool = false
    ) {
        self.init(
            rpcClient: rpcClient,
            checkpoint: checkpoint,
            expectedNetwork: expectedNetwork,
            expectedGenesisHash: expectedGenesisHash,
            proofProfileRatified: proofProfileRatified,
            authorizer: SystemDeviceOwnerProofAuthorizer()
        )
    }

    /// Internal test-only initializer for deterministic DI/mock authorization tests (`@testable import`).
    internal init(
        rpcClient: BitcoinRPCClient,
        checkpoint: WalletLinkChainCheckpoint,
        expectedNetwork: BTCB2Network = .regtest,
        expectedGenesisHash: String = WalletLinkConstants.canonicalRegtestGenesisHash,
        proofProfileRatified: Bool = false,
        authorizer: any WalletOwnershipProofAuthorizer
    ) {
        self.rpcClient = rpcClient
        self.checkpoint = checkpoint
        self.expectedNetwork = expectedNetwork
        self.expectedGenesisHash = expectedGenesisHash.lowercased()
        self.proofProfileRatified = proofProfileRatified
        self.authorizer = authorizer
    }

    /// Fail-closed check verifying the connected local Knots node matches the exact expected
    /// BTCB2 regtest chain, genesis hash, AND positive-height fixture checkpoint block hash
    /// (`checkpoint.checkpointHeight > 0`, `getblockhash(height) == checkpoint.chainInstanceId`).
    public func verifyNodeChainAndInstanceAnchor() async throws {
        guard checkpoint.checkpointHeight > 0 else {
            throw WalletLinkError.invalidChallengeField("checkpoint_height must be > 0")
        }
        guard WalletLinkConstants.isValidChainInstanceId(checkpoint.chainInstanceId) else {
            throw WalletLinkError.chainInstanceMismatch(
                expected: "64-lowercase-hex checkpoint block hash",
                actual: checkpoint.chainInstanceId
            )
        }
        let info = try await rpcClient.getBlockchainInfo()
        guard BTCB2ConsensusValidator.validateChainIdentity(chain: info.chain, expectedNetwork: expectedNetwork) else {
            throw WalletLinkError.networkMismatch(expected: expectedNetwork.chainName, actual: info.chain)
        }
        guard expectedNetwork == .regtest else {
            throw WalletLinkError.networkMismatch(expected: "regtest", actual: expectedNetwork.rawValue)
        }
        guard info.blocks >= checkpoint.checkpointHeight else {
            throw WalletLinkError.chainInstanceMismatch(
                expected: "height >= \(checkpoint.checkpointHeight)",
                actual: "height \(info.blocks)"
            )
        }
        let genesisHash = try await rpcClient.getBlockHash(height: 0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard genesisHash == expectedGenesisHash else {
            throw WalletLinkError.chainInstanceMismatch(expected: expectedGenesisHash, actual: genesisHash)
        }
        let checkpointHash = try await rpcClient.getBlockHash(height: checkpoint.checkpointHeight)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard checkpointHash == checkpoint.chainInstanceId else {
            throw WalletLinkError.chainInstanceMismatch(expected: checkpoint.chainInstanceId, actual: checkpointHash)
        }
    }

    /// Validates challenge, request-bound consent, and real local operator authorization BEFORE any RPC/unlock/consume/sign.
    /// Briefly unlocks the local encrypted descriptor wallet, signs the exact locally reconstructed domain-separated
    /// `sentinel-wallet-link/v1:address.prove` message via private Knots BIP-322 simple (`bip322-simple-p2wpkh-v0`) helper,
    /// self-verifies via `verifymessage`, and unconditionally relocks the wallet.
    public func generateNonSpendingOwnershipProof(
        challenge: WalletLinkChallenge,
        consent: OwnershipProofConsent,
        serverSigningMessage: String? = nil,
        expectedOrigin: String,
        expectedPairingId: String,
        walletName: String,
        ownerUsername: String,
        expectedAccountRef: String? = nil,
        walletPassphrase: String,
        pairingStore: WalletLinkPairingStore,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) async throws -> WalletOwnershipProofArtifact {
        // 1. Verify record ownership & non-terminal status BEFORE any RPC or authorization side effects
        let record = try pairingStore.record(pairingId: expectedPairingId, ownerUsername: ownerUsername, walletName: walletName)
        switch record.state {
        case .revoked:
            throw WalletLinkError.pairingRevoked(expectedPairingId)
        case .expired:
            throw WalletLinkError.challengeExpired
        case .denied:
            throw WalletLinkError.staleAuthorityRejected("Pairing '\(expectedPairingId)' was denied.")
        case .pending, .browserApproved, .proofPending, .verified:
            break
        }

        // 2. Strict challenge validation (protocol, operation, purpose, scope, origin, chain, checkpoint instance, wallet_address, expiry)
        try challenge.validate(
            expectedOrigin: expectedOrigin,
            expectedPairingId: expectedPairingId,
            expectedAddress: record.address,
            expectedChainId: WalletLinkConstants.supportedChainId,
            expectedNetwork: WalletLinkConstants.supportedNetwork,
            expectedChainInstanceId: checkpoint.chainInstanceId,
            expectedAccountRef: expectedAccountRef ?? record.accountRef,
            nowMs: nowMs
        )

        // 3. Reconstruct exact RFC 8785 canonical message locally and reject any mismatched server signing_message
        let canonical = try WalletLinkCanonicalJSON.canonicalJSONString(for: challenge)
        let message = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(serverSigningMessage, against: challenge)

        // 4. Strict request-bound, time-bounded consent binding BEFORE any operator prompt, RPC, unlock, or consume
        try validateRequestBoundConsent(
            consent,
            challenge: challenge,
            expectedOrigin: expectedOrigin,
            expectedPairingId: expectedPairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            expectedCanonicalMessage: message,
            nowMs: nowMs
        )

        // 5. Mandatory real local operator authorization (NO nil / permissive bypass) BEFORE any RPC/unlock/consume/sign
        let authorized: Bool
        do {
            authorized = try await authorizer.authorizeOwnershipProof(consent: consent)
        } catch {
            throw WalletLinkError.unauthenticated("Local operator authorization failed or was canceled: \(error.localizedDescription)")
        }
        guard authorized else {
            throw WalletLinkError.unauthenticated("Active local operator authorization denied ownership proof request '\(challenge.requestId)'.")
        }

        // 6. Atomically consume challenge replay token BEFORE any node RPC/unlock/sign
        let fresh = try pairingStore.consumeChallengeIfFresh(
            pairingId: challenge.pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce
        )
        guard fresh else {
            throw WalletLinkError.replayedRequest(challenge.requestId)
        }

        // 7. Fail-closed chain, genesis, and positive-height checkpoint anchor verification
        try await verifyNodeChainAndInstanceAnchor()

        // 8. Verify address belongs to this wallet and is native SegWit v0 (P2WPKH)
        let addrInfo = try await rpcClient.getWalletLinkAddressInfo(address: challenge.walletAddress, walletName: walletName)
        guard addrInfo.ismine else {
            throw WalletLinkError.walletMismatch("Address '\(challenge.walletAddress)' is not owned by wallet '\(walletName)'.")
        }
        guard addrInfo.iswitness == true && addrInfo.witness_version == 0 else {
            throw WalletLinkError.proofUnsupported("Only native SegWit v0 P2WPKH addresses are supported for BIP-322 simple ownership proof.")
        }

        // 9. Temporarily unlock local encrypted descriptor wallet, sign non-spending message via private helper, and unconditionally relock
        try await rpcClient.walletPassphrase(passphrase: walletPassphrase, timeout: 15, walletName: walletName)
        var proofBase64: String = ""
        var signError: Error?
        do {
            proofBase64 = try await signValidatedOwnershipProofMessage(
                address: challenge.walletAddress,
                validatedDomainMessage: message,
                walletName: walletName
            )
        } catch {
            signError = error
        }

        // Cancellation-independent wallet relock cleanup
        await Task.detached { [rpcClient, walletName] in
            try? await rpcClient.walletLock(walletName: walletName)
        }.value

        if let signError {
            throw signError
        }

        // 10. Validate canonical padded base64 two-item BIP-322 witness and self-verify via pinned Knots node
        _ = try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64(proofBase64)
        let verified = try await rpcClient.verifyMessage(
            address: challenge.walletAddress,
            signature: proofBase64,
            message: message
        )
        guard verified else {
            throw WalletLinkError.proofVerificationFailed("Pinned Knots verifymessage returned false for generated BIP-322 proof.")
        }

        let status: WalletLinkVerificationStatus = proofProfileRatified ? .verified : .unverifiedNoTrading
        return WalletOwnershipProofArtifact(
            pairingId: challenge.pairingId,
            requestId: challenge.requestId,
            address: challenge.walletAddress,
            sigScheme: WalletLinkConstants.sigSchemeBIP322SimpleP2WPKH,
            canonicalJSON: canonical,
            domainSeparatedMessage: message,
            proofBase64: proofBase64,
            verifiedByLocalNode: true,
            verificationStatus: status
        )
    }

    // MARK: - Private Fail-Closed Helpers

    private func validateRequestBoundConsent(
        _ consent: OwnershipProofConsent,
        challenge: WalletLinkChallenge,
        expectedOrigin: String,
        expectedPairingId: String,
        ownerUsername: String,
        walletName: String,
        expectedCanonicalMessage: String,
        nowMs: Int64
    ) throws {
        guard consent.operatorConfirmedNonSpending else {
            throw WalletLinkError.unauthenticated("Operator must explicitly confirm non-spending ownership proof consent.")
        }
        guard consent.pairingId == expectedPairingId,
              consent.pairingId == challenge.pairingId,
              consent.requestId == challenge.requestId,
              consent.nonce == challenge.nonce,
              consent.address == challenge.walletAddress,
              consent.expectedOrigin == expectedOrigin,
              consent.ownerUsername == ownerUsername,
              consent.walletName == walletName,
              consent.canonicalSigningMessage == expectedCanonicalMessage else {
            throw WalletLinkError.staleAuthorityRejected("Ownership proof consent does not match the exact validated challenge/request/origin/wallet context.")
        }
        guard consent.approvedAtMs <= nowMs else {
            throw WalletLinkError.staleAuthorityRejected("Ownership proof consent timestamp is in the future.")
        }
        guard nowMs < consent.expiresAtMs, consent.expiresAtMs <= challenge.expiresAtMs else {
            throw WalletLinkError.challengeExpired
        }
    }

    /// Strictly private low-level RPC call reachable ONLY after challenge, consent, authorization, replay, chain, and address checks pass.
    private func signValidatedOwnershipProofMessage(
        address: String,
        validatedDomainMessage: String,
        walletName: String
    ) async throws -> String {
        guard validatedDomainMessage.hasPrefix(WalletLinkConstants.domainPrefix) else {
            throw WalletLinkError.invalidChallengeField("Ownership proof message missing required domain prefix.")
        }
        return try await rpcClient.call(method: "signmessage", params: [address, validatedDomainMessage], walletName: walletName)
    }
}
