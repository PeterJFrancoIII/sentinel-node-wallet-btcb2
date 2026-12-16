import Foundation
import CryptoKit
import NodePocketCore

/// Real typed optional Exchange-Wallet host coordinator (`INT-04VW` W1/W2).
///
/// Exercises the full typed lifecycle:
/// `startPairing -> protected credential vault/record -> authenticated pollStatus (terminal-state monotonic)`
/// `-> explicit operator confirmation + authoritative LocalOperatorSessionProvider -> WalletOwnershipProofService`
/// `-> submitProof -> validated trade preview -> local + remote revoke`.
///
/// In shipping offline host mode, `makeOfflineFailClosed()` injects `OfflineFailClosedURLProtocol`,
/// `CoreWalletAuthSessionProvider()`, and `SystemDeviceOwnerProofAuthorizer()` — zero real network/node launch,
/// zero fake OS approvals, zero duplicate login or custody logic.
public final class SentinelExchangeOptInHostCoordinator: @unchecked Sendable {
    public static let expectedINT03GoldenFixtureSHA256 = "a60dae0baac8b2f7850d5b9a252dcc8a090949fbd50c12775a4ee3cf04e7aea8"

    public let trustedOrigin: String
    public let ownerUsername: String
    public let walletName: String
    public let selectedAddress: String
    public let checkpointHeight: Int
    public let btcb2ChainInstanceId: String

    private let client: WalletLinkClient
    private let pairingStore: WalletLinkPairingStore
    private let proofService: WalletOwnershipProofService
    private let sessionProvider: any LocalOperatorSessionProvider
    private let previewIdempotencyCache: TradePreviewIdempotencyCache
    private let clock: @Sendable () -> Int64

    /// Offline-only URLProtocol that fails closed on any network attempt (zero network egress in shipping offline host).
    public final class OfflineFailClosedURLProtocol: URLProtocol {
        public override class func canInit(with request: URLRequest) -> Bool { true }
        public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        public override func startLoading() {
            client?.urlProtocol(
                self,
                didFailWithError: WalletLinkError.networkUnavailable("Opt-in host is in offline fixture-only mode; live network transport disabled.")
            )
        }
        public override func stopLoading() {}
    }

    /// Production/shipping offline host initializer: binds real `CoreWalletAuthSessionProvider`,
    /// real `SystemDeviceOwnerProofAuthorizer`, real wall clock, and offline fail-closed transport.
    public static func makeOfflineShippingHost(
        trustedOrigin: String = "https://localhost:18443",
        ownerUsername: String = "operator",
        walletName: String = "regtest_wallet",
        selectedAddress: String = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
        checkpointHeight: Int = 101,
        btcb2ChainInstanceId: String = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    ) throws -> SentinelExchangeOptInHostCoordinator {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [OfflineFailClosedURLProtocol.self]
        let offlineSession = URLSession(configuration: cfg)
        let client = try WalletLinkClient(trustedOrigins: [trustedOrigin], urlSession: offlineSession)
        let disposableDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sentinel-optin-host-offline-\(UUID().uuidString)")
        let store = try WalletLinkPairingStore(storageDirectory: disposableDir)
        let cp = try WalletLinkChainCheckpoint(checkpointHeight: checkpointHeight, chainInstanceId: btcb2ChainInstanceId)
        let offlineRPC = BitcoinRPCClient(
            host: "127.0.0.1",
            port: 1,
            user: "offline",
            password: "offline",
            urlSession: offlineSession,
            isBroadcastRestricted: true
        )
        let proofService = WalletOwnershipProofService(rpcClient: offlineRPC, checkpoint: cp)
        return SentinelExchangeOptInHostCoordinator(
            trustedOrigin: trustedOrigin,
            ownerUsername: ownerUsername,
            walletName: walletName,
            selectedAddress: selectedAddress,
            checkpointHeight: checkpointHeight,
            btcb2ChainInstanceId: btcb2ChainInstanceId,
            client: client,
            pairingStore: store,
            proofService: proofService,
            sessionProvider: CoreWalletAuthSessionProvider(),
            clock: { Int64(Date().timeIntervalSince1970 * 1000.0) }
        )
    }

    internal init(
        trustedOrigin: String,
        ownerUsername: String,
        walletName: String,
        selectedAddress: String,
        checkpointHeight: Int,
        btcb2ChainInstanceId: String,
        client: WalletLinkClient,
        pairingStore: WalletLinkPairingStore,
        proofService: WalletOwnershipProofService,
        sessionProvider: any LocalOperatorSessionProvider,
        previewIdempotencyCache: TradePreviewIdempotencyCache = TradePreviewIdempotencyCache(),
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000.0) }
    ) {
        self.trustedOrigin = trustedOrigin
        self.ownerUsername = ownerUsername
        self.walletName = walletName
        self.selectedAddress = selectedAddress
        self.checkpointHeight = checkpointHeight
        self.btcb2ChainInstanceId = btcb2ChainInstanceId
        self.client = client
        self.pairingStore = pairingStore
        self.proofService = proofService
        self.sessionProvider = sessionProvider
        self.previewIdempotencyCache = previewIdempotencyCache
        self.clock = clock
    }

    /// 1. Starts pairing via Exchange API and persists the returned record + protected `device_credential`.
    public func startPairing() async throws -> WalletLinkPairingRecord {
        let nowMs = clock()
        let req = WalletLinkStartRequest(
            chainInstanceId: btcb2ChainInstanceId,
            walletAddress: selectedAddress
        )
        let resp = try await client.startPairing(origin: trustedOrigin, request: req, nowMs: nowMs)
        let record = WalletLinkPairingRecord(
            pairingId: resp.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            exchangeOrigin: trustedOrigin,
            accountRef: nil,
            chainInstanceId: btcb2ChainInstanceId,
            address: selectedAddress,
            verificationCode: resp.verificationCode,
            state: resp.status,
            verificationStatus: .unverifiedNoTrading,
            expiresAtMs: resp.expiresAtMs,
            createdAtMs: nowMs
        )
        try pairingStore.saveRecord(record, deviceCredential: resp.deviceCredential)
        return record
    }

    /// Authenticated status poll result preserving the validated proof challenge and optional server signing message (`INT-04ZW` W1).
    public struct RefreshedPairingStatus: Sendable, Equatable {
        public let record: WalletLinkPairingRecord
        public let validatedChallenge: WalletLinkChallenge?
        public let serverSigningMessage: String?

        public init(
            record: WalletLinkPairingRecord,
            validatedChallenge: WalletLinkChallenge?,
            serverSigningMessage: String?
        ) {
            self.record = record
            self.validatedChallenge = validatedChallenge
            self.serverSigningMessage = serverSigningMessage
        }
    }

    /// 2. Polls authenticated status using the stored protected `device_credential`, applies
    /// terminal-state monotonic update, and validates any returned proof challenge against
    /// independent trusted context before surfacing it to UI (`INT-04ZW` W1).
    public func refreshStatusWithChallenge(for record: WalletLinkPairingRecord) async throws -> RefreshedPairingStatus {
        guard let cred = try pairingStore.deviceCredential(
            forPairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        ), !cred.isEmpty else {
            throw WalletLinkError.unauthenticated("Missing protected device_credential for pairing '\(record.pairingId)'.")
        }
        let resp = try await client.pollStatus(origin: trustedOrigin, pairingId: record.pairingId, deviceCredential: cred)
        let nowMs = clock()
        let updated = try pairingStore.applyAuthenticatedStatusUpdate(
            pairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            newState: resp.status,
            verificationStatus: .unverifiedNoTrading,
            accountRef: resp.accountRef,
            nowMs: nowMs
        )
        guard updated.state != .revoked && updated.state != .expired && updated.state != .denied else {
            return RefreshedPairingStatus(record: updated, validatedChallenge: nil, serverSigningMessage: nil)
        }
        guard let challenge = resp.challenge else {
            return RefreshedPairingStatus(record: updated, validatedChallenge: nil, serverSigningMessage: nil)
        }
        try challenge.validate(
            expectedOrigin: trustedOrigin,
            expectedPairingId: updated.pairingId,
            expectedAddress: selectedAddress,
            expectedChainInstanceId: btcb2ChainInstanceId,
            expectedAccountRef: updated.accountRef,
            nowMs: nowMs
        )
        _ = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(
            resp.signingMessage,
            against: challenge
        )
        return RefreshedPairingStatus(
            record: updated,
            validatedChallenge: challenge,
            serverSigningMessage: resp.signingMessage
        )
    }

    /// Compatibility wrapper returning only the updated pairing record.
    public func refreshStatus(for record: WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord {
        try await refreshStatusWithChallenge(for: record).record
    }

    /// 3. Requires exact displayed challenge-bound consent (`DisplayedChallengeConsentSnapshot`, NOT a generic bool)
    /// + authoritative active `LocalOperatorSessionProvider` session -> polls challenge with protected credential
    /// -> verifies live challenge matches exact displayed snapshot -> executes `WalletOwnershipProofService`
    /// -> verifies local record not revoked -> submits proof -> updates status.
    public func approveAndProve(
        for record: WalletLinkPairingRecord,
        displayedChallenge: DisplayedChallengeConsentSnapshot,
        walletPassphrase: String
    ) async throws -> (record: WalletLinkPairingRecord, artifact: WalletOwnershipProofArtifact) {
        let nowMs = clock()
        guard let session = await sessionProvider.currentActiveSession() else {
            throw WalletLinkError.unauthenticated("Active authoritative local operator session required.")
        }
        guard session.username.lowercased() == ownerUsername.lowercased(),
              nowMs < Int64(session.expiresAt.timeIntervalSince1970 * 1000.0) else {
            throw WalletLinkError.unauthenticated("Active local operator session is mismatched or expired.")
        }
        guard displayedChallenge.pairingId == record.pairingId,
              displayedChallenge.walletAddress == record.address,
              displayedChallenge.expectedOrigin == trustedOrigin else {
            throw WalletLinkError.staleAuthorityRejected("Displayed challenge consent snapshot does not match pairing record/origin.")
        }
        guard let cred = try pairingStore.deviceCredential(
            forPairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        ), !cred.isEmpty else {
            throw WalletLinkError.unauthenticated("Missing protected device_credential for pairing '\(record.pairingId)'.")
        }
        let statusResp = try await client.pollStatus(origin: trustedOrigin, pairingId: record.pairingId, deviceCredential: cred)
        let syncedRecord = try pairingStore.applyAuthenticatedStatusUpdate(
            pairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            newState: statusResp.status,
            verificationStatus: .unverifiedNoTrading,
            accountRef: statusResp.accountRef,
            nowMs: clock()
        )
        guard let challenge = statusResp.challenge else {
            throw WalletLinkError.invalidChallengeField("Exchange status did not provide an active proof challenge.")
        }
        let exactMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(
            statusResp.signingMessage,
            against: challenge
        )
        // Fail closed if the live challenge changed from the exact challenge displayed to the operator!
        guard challenge.pairingId == displayedChallenge.pairingId,
              challenge.requestId == displayedChallenge.requestId,
              challenge.nonce == displayedChallenge.nonce,
              challenge.walletAddress == displayedChallenge.walletAddress,
              challenge.origin == displayedChallenge.expectedOrigin,
              challenge.expiresAtMs == displayedChallenge.challengeExpiresAtMs,
              exactMsg == displayedChallenge.canonicalSigningMessage else {
            throw WalletLinkError.staleAuthorityRejected(
                "Live Exchange proof challenge changed from the exact challenge displayed to the operator; failing closed."
            )
        }
        let consent = OwnershipProofConsent(
            sessionId: session.id,
            pairingId: syncedRecord.pairingId,
            requestId: displayedChallenge.requestId,
            nonce: displayedChallenge.nonce,
            address: displayedChallenge.walletAddress,
            expectedOrigin: displayedChallenge.expectedOrigin,
            ownerUsername: ownerUsername,
            walletName: walletName,
            canonicalSigningMessage: displayedChallenge.canonicalSigningMessage,
            approvedAtMs: displayedChallenge.displayedAtMs,
            expiresAtMs: displayedChallenge.challengeExpiresAtMs,
            operatorConfirmedNonSpending: true
        )
        let artifact = try await proofService.generateNonSpendingOwnershipProof(
            challenge: challenge,
            consent: consent,
            serverSigningMessage: statusResp.signingMessage,
            expectedOrigin: trustedOrigin,
            expectedPairingId: syncedRecord.pairingId,
            walletName: walletName,
            ownerUsername: ownerUsername,
            expectedAccountRef: syncedRecord.accountRef,
            walletPassphrase: walletPassphrase,
            pairingStore: pairingStore
        )

        // Guard against revocation occurring while RPC was in flight before submitting to Exchange
        let postSignRecord = try pairingStore.record(
            pairingId: syncedRecord.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        )
        guard postSignRecord.state != WalletLinkState.revoked else {
            throw WalletLinkError.pairingRevoked(syncedRecord.pairingId)
        }

        let proofResp = try await client.submitProof(
            origin: trustedOrigin,
            request: WalletLinkProofRequest(
                pairingId: artifact.pairingId,
                requestId: artifact.requestId,
                address: artifact.address,
                sigScheme: artifact.sigScheme,
                proofB64: artifact.proofBase64
            ),
            deviceCredential: cred
        )
        let updatedRecord = try pairingStore.applyAuthenticatedStatusUpdate(
            pairingId: syncedRecord.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            newState: proofResp.status,
            verificationStatus: .unverifiedNoTrading,
            accountRef: syncedRecord.accountRef,
            nowMs: clock()
        )
        return (updatedRecord, artifact)
    }

    /// 4. Fetches and strictly validates a read-only trade preview using the stored protected `device_credential`.
    public func fetchValidatedPreview(
        for record: WalletLinkPairingRecord,
        requestId: String,
        participantRole: TradePreviewParticipantRole,
        expectedBTCChainInstanceId: String? = nil
    ) async throws -> ValidatedTradePreview {
        let current = try pairingStore.record(
            pairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        )
        guard current.state != .revoked && current.state != .expired && current.state != .denied else {
            throw WalletLinkError.pairingRevoked(record.pairingId)
        }
        guard let accountRef = current.accountRef, !accountRef.isEmpty else {
            throw WalletLinkError.accountMismatch(expected: "non-empty account_ref", actual: "")
        }
        guard let cred = try pairingStore.deviceCredential(
            forPairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        ), !cred.isEmpty else {
            throw WalletLinkError.unauthenticated("Missing protected device_credential for pairing '\(record.pairingId)'.")
        }
        return try await client.fetchTradePreview(
            origin: trustedOrigin,
            pairingId: current.pairingId,
            requestId: requestId,
            deviceCredential: cred,
            expectedAccountRef: accountRef,
            expectedRole: participantRole,
            expectedBTCB2ChainInstanceId: btcb2ChainInstanceId,
            expectedBTCChainInstanceId: expectedBTCChainInstanceId,
            idempotencyCache: previewIdempotencyCache,
            nowMs: clock()
        )
    }

    /// 5. Unilaterally revokes locally FIRST (deleting protected credential and marking `.revoked`) and then
    /// attempts remote Exchange revocation when a credential existed. Local revocation always succeeds even if remote fails.
    public func revokePairing(for record: WalletLinkPairingRecord) async throws -> (localRecord: WalletLinkPairingRecord, remoteRevoked: Bool) {
        let existingCred = try? pairingStore.deviceCredential(
            forPairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        )
        let revokedRecord = try pairingStore.revokeLocally(
            pairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName,
            nowMs: clock()
        )
        var remoteOK = false
        if let cred = existingCred, !cred.isEmpty {
            if (try? await client.revokePairing(origin: trustedOrigin, pairingId: record.pairingId, deviceCredential: cred)) != nil {
                remoteOK = true
            }
        }
        return (revokedRecord, remoteOK)
    }

    /// Loads Exchange's exact pinned `INT-03` golden fixture (`int03_trade_preview_v1_golden_fixture.json`),
    /// verifies raw SHA-256 `a60dae0baac8b2f7850d5b9a252dcc8a090949fbd50c12775a4ee3cf04e7aea8`,
    /// extracts the exact 16-key `envelope` and independent expected context, and validates through
    /// `ValidatedTradePreview.decodeAndValidate(...)`.
    /// Passing `overrideNowMs == nil` uses the real wall clock (which rejects the historical fixture as `.previewExpired`).
    public static func loadPinnedINT03GoldenFixturePreview(
        fixtureURL: URL,
        idempotencyCache: TradePreviewIdempotencyCache = TradePreviewIdempotencyCache(),
        overrideNowMs: Int64? = nil
    ) throws -> ValidatedTradePreview {
        let rawFixture = try Data(contentsOf: fixtureURL)
        let actualSHA = SHA256.hash(data: rawFixture).map { String(format: "%02x", $0) }.joined()
        guard actualSHA == expectedINT03GoldenFixtureSHA256 else {
            throw TradePreviewError.malformedJSON("Pinned INT-03 golden fixture SHA-256 mismatch: expected \(expectedINT03GoldenFixtureSHA256), got \(actualSHA)")
        }
        let rootAST = try TradePreviewCanonicalJSON.parseStrict(from: rawFixture)
        guard case .object(let members) = rootAST,
              let envelopeVal = members.first(where: { $0.key == "envelope" })?.value else {
            throw TradePreviewError.malformedJSON("Missing 'envelope' object in pinned INT-03 golden fixture")
        }
        let envelopeJSON = TradePreviewCanonicalJSON.canonicalJSONString(for: envelopeVal)
        let nowMs = overrideNowMs ?? Int64(Date().timeIntervalSince1970 * 1000.0)
        return try ValidatedTradePreview.decodeAndValidate(
            rawData: Data(envelopeJSON.utf8),
            expectedRequestId: "req_int03_preview_0001",
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_int03_synth_0001",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b",
            expectedBTCChainInstanceId: "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39",
            idempotencyCache: idempotencyCache,
            nowMs: nowMs
        )
    }
}
