import Foundation
import NodePocketCore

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
/// and enforces operator auth, wallet ownership, regtest chain/instance anchor, P2WPKH address checks,
/// and cancellation-independent wallet relock.
public final class WalletOwnershipProofService: @unchecked Sendable {
    private let rpcClient: BitcoinRPCClient
    private let expectedNetwork: BTCB2Network
    private let expectedGenesisHash: String
    private let checkpoint: WalletLinkChainCheckpoint
    private let proofProfileRatified: Bool

    public init(
        rpcClient: BitcoinRPCClient,
        checkpoint: WalletLinkChainCheckpoint,
        expectedNetwork: BTCB2Network = .regtest,
        expectedGenesisHash: String = WalletLinkConstants.canonicalRegtestGenesisHash,
        proofProfileRatified: Bool = false
    ) {
        self.rpcClient = rpcClient
        self.checkpoint = checkpoint
        self.expectedNetwork = expectedNetwork
        self.expectedGenesisHash = expectedGenesisHash.lowercased()
        self.proofProfileRatified = proofProfileRatified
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

    /// Validates challenge & wallet ownership, briefly unlocks the local encrypted descriptor wallet,
    /// signs the exact locally reconstructed domain-separated `sentinel-wallet-link/v1:address.prove` message
    /// via Knots BIP-322 simple (`bip322-simple-p2wpkh-v0`), self-verifies via `verifymessage`,
    /// and unconditionally relocks the wallet.
    public func generateNonSpendingOwnershipProof(
        challenge: WalletLinkChallenge,
        serverSigningMessage: String? = nil,
        expectedOrigin: String,
        expectedPairingId: String,
        walletName: String,
        ownerUsername: String,
        expectedAccountRef: String? = nil,
        walletPassphrase: String,
        pairingStore: WalletLinkPairingStore,
        authValidator: (@Sendable () async -> Bool)? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) async throws -> WalletOwnershipProofArtifact {
        if let validateAuth = authValidator, await !validateAuth() {
            throw WalletLinkError.unauthenticated("Active local operator session required to approve ownership proof.")
        }

        // 1. Verify record ownership & non-terminal status (never sign after revoke/expiry/denial)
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

        // 2. Fail-closed chain, genesis, and positive-height checkpoint anchor verification
        try await verifyNodeChainAndInstanceAnchor()

        // 3. Strict challenge validation (protocol, operation, purpose, scope, origin, chain, checkpoint instance, wallet_address, expiry)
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

        // 4. Verify address belongs to this wallet and is native SegWit v0 (P2WPKH)
        let addrInfo = try await rpcClient.getWalletLinkAddressInfo(address: challenge.walletAddress, walletName: walletName)
        guard addrInfo.ismine else {
            throw WalletLinkError.walletMismatch("Address '\(challenge.walletAddress)' is not owned by wallet '\(walletName)'.")
        }
        guard addrInfo.iswitness == true && addrInfo.witness_version == 0 else {
            throw WalletLinkError.proofUnsupported("Only native SegWit v0 P2WPKH addresses are supported for BIP-322 simple ownership proof.")
        }

        // 5. Build exact RFC 8785 canonical message locally and reject any mismatched server signing_message
        let canonical = try WalletLinkCanonicalJSON.canonicalJSONString(for: challenge)
        let message = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(serverSigningMessage, against: challenge)

        // 6. Reject challenge replay atomically
        let fresh = try pairingStore.consumeChallengeIfFresh(
            pairingId: challenge.pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce
        )
        guard fresh else {
            throw WalletLinkError.replayedRequest(challenge.requestId)
        }

        // 7. Temporarily unlock local encrypted descriptor wallet, sign non-spending message, and unconditionally relock
        try await rpcClient.walletPassphrase(passphrase: walletPassphrase, timeout: 15, walletName: walletName)
        var proofBase64: String = ""
        var signError: Error?
        do {
            proofBase64 = try await rpcClient.signOwnershipProofMessage(
                address: challenge.walletAddress,
                message: message,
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

        // 8. Validate canonical padded base64 two-item BIP-322 witness and self-verify via pinned Knots node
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
}
