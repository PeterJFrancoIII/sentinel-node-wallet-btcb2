import Foundation
import NodePocketCore

/// Authoritative local operator session provider (`INT-04VW` W2).
/// Eliminates caller-generated session IDs/expiries by reading the active `WalletAuthCapability`
/// from root `NodePocketCore.WalletAuthCoordinator` without duplicating login or custody logic.
public protocol LocalOperatorSessionProvider: Sendable {
    func currentActiveSession() async -> WalletAuthCapability?
}

/// Production session provider backed directly by an authoritative `NodePocketCore.WalletAuthCoordinator` actor.
/// Fails closed (`nil` session) if no authoritative coordinator is supplied.
public struct CoreWalletAuthSessionProvider: LocalOperatorSessionProvider {
    private let coordinator: WalletAuthCoordinator?

    public init(coordinator: WalletAuthCoordinator? = nil) {
        self.coordinator = coordinator
    }

    public func currentActiveSession() async -> WalletAuthCapability? {
        guard let coordinator else { return nil }
        return await coordinator.currentSession
    }
}

/// Explicit, request-bound, session-bound, time-bounded local operator consent for a single
/// non-spending ownership proof (`INT-04VW` W2).
public struct OwnershipProofConsent: Sendable, Equatable {
    public let sessionId: UUID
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
        sessionId: UUID,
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
        self.sessionId = sessionId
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
///
/// In-flight serialization note: admission & atomic replay reservation are serialized against
/// `WalletLinkPairingStore`'s internal lock and re-verified after awaited OS consent AND after awaited
/// `walletPassphrase` unlock immediately before `signmessage` dispatch; once the `signmessage` HTTP RPC
/// is in flight on the wire, local revocation cannot preempt an already-dispatched RPC, so callers must
/// still apply terminal-state monotonicity before submitting any resulting proof to Exchange.
public final class WalletOwnershipProofService: @unchecked Sendable {
    private let rpcClient: BitcoinRPCClient
    private let expectedNetwork: BTCB2Network
    private let expectedGenesisHash: String
    private let checkpoint: WalletLinkChainCheckpoint
    private let authorizer: any WalletOwnershipProofAuthorizer
    private let sessionProvider: any LocalOperatorSessionProvider
    private let clock: @Sendable () -> Int64
    /// Frozen unratified posture (`proof_profile_ratified = false`, `trading_enabled = false`).
    public let proofProfileRatified: Bool = false

    /// Production initializer: ALWAYS binds `SystemDeviceOwnerProofAuthorizer`,
    /// `CoreWalletAuthSessionProvider` (`WalletAuthCoordinator.shared`), real wall clock,
    /// and frozen unratified status (`proofProfileRatified = false`).
    public convenience init(
        rpcClient: BitcoinRPCClient,
        checkpoint: WalletLinkChainCheckpoint,
        sessionProvider: any LocalOperatorSessionProvider = CoreWalletAuthSessionProvider(),
        expectedNetwork: BTCB2Network = .regtest,
        expectedGenesisHash: String = WalletLinkConstants.canonicalRegtestGenesisHash
    ) {
        self.init(
            rpcClient: rpcClient,
            checkpoint: checkpoint,
            expectedNetwork: expectedNetwork,
            expectedGenesisHash: expectedGenesisHash,
            authorizer: SystemDeviceOwnerProofAuthorizer(),
            sessionProvider: sessionProvider,
            clock: { Int64(Date().timeIntervalSince1970 * 1000.0) }
        )
    }

    /// Internal test-only initializer for deterministic DI/mock authorization, session & clock tests (`@testable import`).
    internal init(
        rpcClient: BitcoinRPCClient,
        checkpoint: WalletLinkChainCheckpoint,
        expectedNetwork: BTCB2Network = .regtest,
        expectedGenesisHash: String = WalletLinkConstants.canonicalRegtestGenesisHash,
        authorizer: any WalletOwnershipProofAuthorizer,
        sessionProvider: any LocalOperatorSessionProvider,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000.0) }
    ) {
        self.rpcClient = rpcClient
        self.checkpoint = checkpoint
        self.expectedNetwork = expectedNetwork
        self.expectedGenesisHash = expectedGenesisHash.lowercased()
        self.authorizer = authorizer
        self.sessionProvider = sessionProvider
        self.clock = clock
    }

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
        pairingStore: WalletLinkPairingStore
    ) async throws -> WalletOwnershipProofArtifact {
        let prePromptNowMs = clock()

        // 1. Authoritative local operator session + strict pairing eligibility check
        try await validateAuthoritativeSession(consent: consent, ownerUsername: ownerUsername, nowMs: prePromptNowMs)
        let record = try loadEligiblePairingRecord(
            pairingStore: pairingStore,
            pairingId: expectedPairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            nowMs: prePromptNowMs
        )

        // 2. Strict challenge validation
        try challenge.validate(
            expectedOrigin: expectedOrigin,
            expectedPairingId: expectedPairingId,
            expectedAddress: record.address,
            expectedChainId: WalletLinkConstants.supportedChainId,
            expectedNetwork: WalletLinkConstants.supportedNetwork,
            expectedChainInstanceId: checkpoint.chainInstanceId,
            expectedAccountRef: expectedAccountRef ?? record.accountRef,
            nowMs: prePromptNowMs
        )

        // 3. Reconstruct exact RFC 8785 canonical message locally
        let canonical = try WalletLinkCanonicalJSON.canonicalJSONString(for: challenge)
        let message = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(serverSigningMessage, against: challenge)

        // 4. Strict request-bound, session-bound, time-bounded consent validation BEFORE operator prompt
        try validateRequestBoundConsent(
            consent,
            challenge: challenge,
            expectedOrigin: expectedOrigin,
            expectedPairingId: expectedPairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            expectedCanonicalMessage: message,
            nowMs: prePromptNowMs
        )

        // 5. Mandatory real local operator OS authorization (NO nil / permissive bypass)
        let authorized: Bool
        do {
            authorized = try await authorizer.authorizeOwnershipProof(consent: consent)
        } catch {
            throw WalletLinkError.unauthenticated("Local operator authorization failed or was canceled: \(error.localizedDescription)")
        }
        guard authorized else {
            throw WalletLinkError.unauthenticated("Active local operator authorization denied ownership proof request '\(challenge.requestId)'.")
        }

        // 6. POST-PROMPT FRESH-CLOCK, SESSION, REVOCATION & ATOMIC REPLAY RESERVATION
        try Task.checkCancellation()
        let postPromptNowMs = clock()
        try await validateAuthoritativeSession(consent: consent, ownerUsername: ownerUsername, nowMs: postPromptNowMs)
        try validateRequestBoundConsent(
            consent,
            challenge: challenge,
            expectedOrigin: expectedOrigin,
            expectedPairingId: expectedPairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            expectedCanonicalMessage: message,
            nowMs: postPromptNowMs
        )
        guard postPromptNowMs < challenge.expiresAtMs else {
            throw WalletLinkError.challengeExpired
        }
        try pairingStore.reserveEligibleChallengeAtomically(
            pairingId: challenge.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            expectedOrigin: expectedOrigin,
            expectedAddress: challenge.walletAddress,
            expectedChainInstanceId: checkpoint.chainInstanceId,
            requestId: challenge.requestId,
            nonce: challenge.nonce,
            nowMs: postPromptNowMs
        )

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

        // 8b. FRESH AUTHORITATIVE SESSION + EXPIRY + ELIGIBLE IMMUTABLE PAIRING CHECK
        // IMMEDIATELY BEFORE walletPassphrase (after awaited node/ownership RPCs!) (`INT-04XW` W2)
        try Task.checkCancellation()
        let preUnlockNowMs = clock()
        try await validateAuthoritativeSession(consent: consent, ownerUsername: ownerUsername, nowMs: preUnlockNowMs)
        let preUnlockRecord = try loadEligiblePairingRecord(
            pairingStore: pairingStore,
            pairingId: expectedPairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            nowMs: preUnlockNowMs
        )
        guard preUnlockRecord.exchangeOrigin == expectedOrigin,
              preUnlockRecord.address == challenge.walletAddress,
              preUnlockRecord.chainInstanceId == checkpoint.chainInstanceId else {
            throw WalletLinkError.staleAuthorityRejected("Immutable pairing context drifted before wallet unlock.")
        }
        guard preUnlockNowMs < consent.expiresAtMs && preUnlockNowMs < challenge.expiresAtMs else {
            throw WalletLinkError.challengeExpired
        }

        // 9. Unlock wallet -> RE-CHECK actual session, revocation, expiry & cancellation AFTER awaited unlock
        // immediately before `signmessage` dispatch -> RELOCK ON ALL UNLOCK OUTCOMES (including uncertain unlock error!)
        var proofBase64: String = ""
        var operationError: Error?
        do {
            try await rpcClient.walletPassphrase(passphrase: walletPassphrase, timeout: 15, walletName: walletName)
            try Task.checkCancellation()
            let preSignNowMs = clock()
            try await validateAuthoritativeSession(consent: consent, ownerUsername: ownerUsername, nowMs: preSignNowMs)
            _ = try loadEligiblePairingRecord(
                pairingStore: pairingStore,
                pairingId: expectedPairingId,
                ownerUsername: ownerUsername,
                walletName: walletName,
                nowMs: preSignNowMs
            )
            guard preSignNowMs < consent.expiresAtMs && preSignNowMs < challenge.expiresAtMs else {
                throw WalletLinkError.challengeExpired
            }
            proofBase64 = try await signValidatedOwnershipProofMessage(
                address: challenge.walletAddress,
                validatedDomainMessage: message,
                walletName: walletName
            )
        } catch {
            operationError = error
        }

        // Cancellation-independent wallet relock on ALL unlock outcomes (including uncertain walletPassphrase error)
        let relockError: Error? = await Task.detached { [rpcClient, walletName] () -> Error? in
            do {
                try await rpcClient.walletLock(walletName: walletName)
                return nil
            } catch {
                return error
            }
        }.value

        if let relockError {
            throw WalletLinkError.walletRelockFailed(relockError.localizedDescription)
        }
        if let operationError {
            throw operationError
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

        return WalletOwnershipProofArtifact(
            pairingId: challenge.pairingId,
            requestId: challenge.requestId,
            address: challenge.walletAddress,
            sigScheme: WalletLinkConstants.sigSchemeBIP322SimpleP2WPKH,
            canonicalJSON: canonical,
            domainSeparatedMessage: message,
            proofBase64: proofBase64,
            verifiedByLocalNode: true,
            verificationStatus: .unverifiedNoTrading
        )
    }

    // MARK: - Private Fail-Closed Helpers

    private func validateAuthoritativeSession(
        consent: OwnershipProofConsent,
        ownerUsername: String,
        nowMs: Int64
    ) async throws {
        guard let session = await sessionProvider.currentActiveSession() else {
            throw WalletLinkError.unauthenticated("No active authoritative local operator session.")
        }
        guard session.id == consent.sessionId else {
            throw WalletLinkError.unauthenticated("Ownership proof consent session does not match active local operator session.")
        }
        guard session.username.lowercased() == ownerUsername.lowercased() else {
            throw WalletLinkError.unauthenticated("Active local operator session username does not match pairing owner.")
        }
        let sessionExpiresAtMs = Int64(session.expiresAt.timeIntervalSince1970 * 1000.0)
        guard nowMs < sessionExpiresAtMs else {
            throw WalletLinkError.unauthenticated("Active local operator session has expired.")
        }
    }

    private func loadEligiblePairingRecord(
        pairingStore: WalletLinkPairingStore,
        pairingId: String,
        ownerUsername: String,
        walletName: String,
        nowMs: Int64
    ) throws -> WalletLinkPairingRecord {
        let record = try pairingStore.record(pairingId: pairingId, ownerUsername: ownerUsername, walletName: walletName)
        guard nowMs < record.expiresAtMs else {
            throw WalletLinkError.challengeExpired
        }
        switch record.state {
        case .browserApproved, .proofPending:
            return record
        case .revoked:
            throw WalletLinkError.pairingRevoked(pairingId)
        case .expired:
            throw WalletLinkError.challengeExpired
        case .denied:
            throw WalletLinkError.staleAuthorityRejected("Pairing '\(pairingId)' was denied.")
        case .pending:
            throw WalletLinkError.staleAuthorityRejected("Pairing '\(pairingId)' is still pending browser approval and not eligible for proof signing.")
        case .verified:
            throw WalletLinkError.staleAuthorityRejected("Pairing '\(pairingId)' is already verified; refusing redundant proof signing.")
        }
    }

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
            throw WalletLinkError.staleAuthorityRejected("Ownership proof consent does not match the exact validated challenge/session/request/origin/wallet context.")
        }
        guard consent.approvedAtMs <= nowMs else {
            throw WalletLinkError.staleAuthorityRejected("Ownership proof consent timestamp is in the future.")
        }
        guard nowMs < consent.expiresAtMs, consent.expiresAtMs <= challenge.expiresAtMs else {
            throw WalletLinkError.challengeExpired
        }
    }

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
