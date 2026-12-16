import Foundation
import Combine
import NodePocketCore

/// Shared UI controller for the separate non-shipping `SentinelExchangeH5DisposableHost` (`INT-04ZW` W1).
///
/// Owns the exact end-user H5 workflow state and actions:
/// `login -> startPairing -> refreshStatus (validates & surfaces exact challenge) -> explicit user confirmation`
/// `-> capture DisplayedChallengeConsentSnapshot -> approveAndProve -> fetchValidatedPreview -> revokePairing`.
///
/// Invariants:
/// - Never auto-confirms `userConfirmedNonSpending` (always defaults to `false`).
/// - Invalidates `displayedChallenge`, `displayedSnapshot`, and `userConfirmedNonSpending` on any
///   refresh mismatch, expiry, revocation, cancel, or logout.
/// - Requires a fresh active operator session via `sessionProvider` for every sensitive action.
@MainActor
public final class H5DisposableHostController: ObservableObject {
    public let composition: H5DisposableNativeTestHostComposition?
    public let hostCoordinator: SentinelExchangeOptInHostCoordinator
    public let sessionProvider: any LocalOperatorSessionProvider
    public let btcChainInstanceId: String
    private let clock: @Sendable () -> Int64
    private var isProofInFlight: Bool = false

    @Published public private(set) var isAuthenticated: Bool = false
    @Published public private(set) var durableAuthState: DurableAuthState = .unknown
    @Published public private(set) var pendingEnrollmentProvisioning: (secretBase32: String, otpauthURI: String, recoveryCodes: [String])?
    @Published public private(set) var activeRecord: WalletLinkPairingRecord?
    @Published public private(set) var displayedChallenge: WalletLinkChallenge?
    @Published public private(set) var displayedServerSigningMessage: String?
    @Published public private(set) var displayedSnapshot: DisplayedChallengeConsentSnapshot?
    @Published public var userConfirmedNonSpending: Bool = false {
        didSet {
            if !userConfirmedNonSpending {
                displayedSnapshot = nil
            }
        }
    }
    @Published public private(set) var validatedPreview: ValidatedTradePreview?
    @Published public private(set) var statusBanner: String = "Awaiting local disposable operator login via WalletAuthCoordinator."
    @Published public private(set) var lastErrorMessage: String?

    /// Production H5 disposable host controller initializer backed by real `H5DisposableNativeTestHostComposition`.
    public init(composition: H5DisposableNativeTestHostComposition) {
        self.composition = composition
        self.hostCoordinator = composition.hostCoordinator
        self.sessionProvider = composition.sessionProvider
        self.btcChainInstanceId = composition.manifest.btcChainInstanceId
        self.clock = { Int64(Date().timeIntervalSince1970 * 1000.0) }
        Task { [weak self] in
            await self?.refreshDurableAuthState()
        }
    }

    public func refreshDurableAuthState() async {
        guard let composition else { return }
        durableAuthState = await composition.authCoordinator.evaluateDurableAuthState()
        if case .pristineUnenrolled = durableAuthState {
            statusBanner = "Fresh disposable root detected. Enroll local disposable operator before login."
        } else if case .enrolled = durableAuthState, !isAuthenticated {
            statusBanner = "Disposable operator enrolled. Log in with password + 6-digit TOTP."
        }
    }

    public func beginFirstRunEnrollment() async throws -> (secretBase32: String, otpauthURI: String, recoveryCodes: [String]) {
        guard let composition else {
            throw WalletLinkError.unauthenticated("No real WalletAuthCoordinator attached.")
        }
        let state = await composition.authCoordinator.evaluateDurableAuthState()
        durableAuthState = state
        guard case .pristineUnenrolled = state else {
            throw WalletLinkError.staleAuthorityRejected("First-run enrollment requires pristine unenrolled disposable root.")
        }
        let provisioned = try await composition.authCoordinator.generateEnrollmentSecret(
            username: composition.manifest.disposableOperatorUsername
        )
        pendingEnrollmentProvisioning = provisioned
        statusBanner = "Add TOTP secret in authenticator app and enter a 6-digit TOTP code + strong password to complete isolated enrollment."
        return provisioned
    }

    public func completeFirstRunEnrollment(password: String, totpCode: String) async throws {
        guard let composition else {
            throw WalletLinkError.unauthenticated("No real WalletAuthCoordinator attached.")
        }
        guard let provisioned = pendingEnrollmentProvisioning else {
            throw WalletLinkError.staleAuthorityRejected("Begin first-run enrollment to generate isolated TOTP provisioning first.")
        }
        lastErrorMessage = nil
        do {
            _ = try await composition.authCoordinator.enroll(
                username: composition.manifest.disposableOperatorUsername,
                password: password,
                secretBase32: provisioned.secretBase32,
                totpCode: totpCode,
                recoveryCodes: provisioned.recoveryCodes
            )
            pendingEnrollmentProvisioning = nil
            durableAuthState = await composition.authCoordinator.evaluateDurableAuthState()
            let session = await sessionProvider.currentActiveSession()
            isAuthenticated = (session != nil)
            statusBanner = "Isolated disposable operator enrolled and authenticated via core WalletAuthCoordinator."
        } catch {
            isAuthenticated = false
            lastErrorMessage = error.localizedDescription
            statusBanner = "Isolated enrollment failed closed: \(error.localizedDescription)"
            throw error
        }
    }

    public func verifyFreshOperatorCredentials(password: String, totpOrRecoveryCode: String, time: TimeInterval = Date().timeIntervalSince1970) async throws {
        guard let composition else {
            throw WalletLinkError.unauthenticated("No real WalletAuthCoordinator attached.")
        }
        _ = try await requireFreshOperatorSession()
        try await composition.authCoordinator.verifyFreshCredentials(
            username: composition.manifest.disposableOperatorUsername,
            password: password,
            totpOrRecoveryCode: totpOrRecoveryCode,
            time: time
        )
        statusBanner = "Fresh disposable operator credentials re-verified."
    }

    public func cleanupDisposableOperatorAccount() async throws {
        guard let composition else { return }
        invalidateDisplayedChallenge()
        validatedPreview = nil
        pendingEnrollmentProvisioning = nil
        try await composition.authCoordinator.purgeOperatorRecord(
            username: composition.manifest.disposableOperatorUsername
        )
        isAuthenticated = false
        durableAuthState = await composition.authCoordinator.evaluateDurableAuthState()
        statusBanner = "Disposable operator record and isolated credentials purged."
    }

    /// Internal test-only initializer exercising the EXACT same UI controller/actions with mock transport/RPC.
    internal init(
        hostCoordinator: SentinelExchangeOptInHostCoordinator,
        sessionProvider: any LocalOperatorSessionProvider,
        btcChainInstanceId: String,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000.0) }
    ) {
        self.composition = nil
        self.hostCoordinator = hostCoordinator
        self.sessionProvider = sessionProvider
        self.btcChainInstanceId = btcChainInstanceId
        self.clock = clock
    }

    public func invalidateDisplayedChallenge(reason: String? = nil) {
        displayedChallenge = nil
        displayedServerSigningMessage = nil
        displayedSnapshot = nil
        userConfirmedNonSpending = false
        if let reason {
            statusBanner = reason
        }
    }

    public func login(password: String, totpCode: String, time: TimeInterval = Date().timeIntervalSince1970) async throws {
        guard let composition else {
            throw WalletLinkError.unauthenticated("No real WalletAuthCoordinator attached.")
        }
        lastErrorMessage = nil
        do {
            _ = try await composition.authCoordinator.login(
                username: composition.manifest.disposableOperatorUsername,
                password: password,
                totpCode: totpCode,
                time: time
            )
            let session = await sessionProvider.currentActiveSession()
            isAuthenticated = (session != nil)
            if isAuthenticated {
                statusBanner = "Authenticated disposable operator session via core WalletAuthCoordinator."
            } else {
                invalidateDisplayedChallenge(reason: "Login did not yield an active operator session.")
                throw WalletLinkError.unauthenticated("Login did not yield an active operator session.")
            }
        } catch {
            isAuthenticated = false
            invalidateDisplayedChallenge()
            lastErrorMessage = error.localizedDescription
            statusBanner = "Login failed closed: \(error.localizedDescription)"
            throw error
        }
    }

    public func logout() async {
        if let composition {
            await composition.authCoordinator.invalidateSession()
        }
        isAuthenticated = false
        validatedPreview = nil
        invalidateDisplayedChallenge(reason: "Operator session logged out; displayed challenge and confirmation cleared.")
    }

    @discardableResult
    public func requireFreshOperatorSession() async throws -> WalletAuthCapability {
        guard let session = await sessionProvider.currentActiveSession() else {
            isAuthenticated = false
            invalidateDisplayedChallenge()
            throw WalletLinkError.unauthenticated("Fresh active local operator session required.")
        }
        let nowMs = clock()
        guard session.username.lowercased() == hostCoordinator.ownerUsername.lowercased(),
              nowMs < Int64(session.expiresAt.timeIntervalSince1970 * 1000.0) else {
            isAuthenticated = false
            invalidateDisplayedChallenge()
            throw WalletLinkError.unauthenticated("Active local operator session is mismatched or expired.")
        }
        isAuthenticated = true
        return session
    }

    @discardableResult
    public func startPairing() async throws -> WalletLinkPairingRecord {
        _ = try await requireFreshOperatorSession()
        lastErrorMessage = nil
        invalidateDisplayedChallenge()
        validatedPreview = nil
        let record = try await hostCoordinator.startPairing()
        activeRecord = record
        statusBanner = "Pairing started (\(record.verificationCode)). Approve in Exchange browser, then Check Status."
        return record
    }

    @discardableResult
    public func refreshStatus() async throws -> WalletLinkPairingRecord {
        _ = try await requireFreshOperatorSession()
        guard let rec = activeRecord else {
            throw WalletLinkError.invalidChallengeField("No active pairing record to refresh.")
        }
        lastErrorMessage = nil
        do {
            let refreshed = try await hostCoordinator.refreshStatusWithChallenge(for: rec)
            activeRecord = refreshed.record
            guard let newChallenge = refreshed.validatedChallenge else {
                invalidateDisplayedChallenge(reason: "Pairing status refreshed (\(refreshed.record.state.rawValue)); no active ownership challenge.")
                return refreshed.record
            }
            if newChallenge != displayedChallenge || refreshed.serverSigningMessage != displayedServerSigningMessage {
                // Any challenge change MUST clear prior confirmation/snapshot so operator must review & confirm the new challenge.
                displayedSnapshot = nil
                userConfirmedNonSpending = false
            }
            displayedChallenge = newChallenge
            displayedServerSigningMessage = refreshed.serverSigningMessage
            statusBanner = "Validated ownership challenge received (request \(newChallenge.requestId)). Review displayed fields and confirm."
            return refreshed.record
        } catch {
            invalidateDisplayedChallenge()
            lastErrorMessage = error.localizedDescription
            statusBanner = "Status/challenge refresh rejected fail-closed: \(error.localizedDescription)"
            throw error
        }
    }

    /// Captures `DisplayedChallengeConsentSnapshot` ONLY after explicit user confirmation (`userConfirmedNonSpending == true`).
    @discardableResult
    public func confirmDisplayedChallengeNonSpending() async throws -> DisplayedChallengeConsentSnapshot {
        _ = try await requireFreshOperatorSession()
        guard userConfirmedNonSpending else {
            displayedSnapshot = nil
            throw WalletLinkError.staleAuthorityRejected("Explicit operator non-spending confirmation is required before proof signing.")
        }
        guard let challenge = displayedChallenge else {
            displayedSnapshot = nil
            throw WalletLinkError.staleAuthorityRejected("No validated displayed ownership challenge is present.")
        }
        let nowMs = clock()
        guard nowMs < challenge.expiresAtMs else {
            invalidateDisplayedChallenge(reason: "Displayed ownership challenge expired; refresh required.")
            throw WalletLinkError.challengeExpired
        }
        let snapshot = try DisplayedChallengeConsentSnapshot.fromDisplayedChallenge(
            challenge,
            serverSigningMessage: displayedServerSigningMessage,
            displayedAtMs: nowMs
        )
        displayedSnapshot = snapshot
        return snapshot
    }

    public func cancelDisplayedChallenge() {
        invalidateDisplayedChallenge(reason: "Displayed ownership challenge canceled by operator.")
    }

    @discardableResult
    public func approveAndProve(walletPassphrase: String) async throws -> (record: WalletLinkPairingRecord, artifact: WalletOwnershipProofArtifact) {
        // W3: Disallow concurrent reuse and capture + consume the matching snapshot BEFORE the first await!
        guard isAuthenticated else {
            invalidateDisplayedChallenge()
            throw WalletLinkError.unauthenticated("Fresh active local operator session required.")
        }
        guard !isProofInFlight else {
            throw WalletLinkError.staleAuthorityRejected("An ownership proof request is already in flight; concurrent reuse denied.")
        }
        guard let rec = activeRecord else {
            throw WalletLinkError.staleAuthorityRejected("No active pairing record.")
        }
        guard userConfirmedNonSpending, let challenge = displayedChallenge, let snapshot = displayedSnapshot else {
            displayedSnapshot = nil
            userConfirmedNonSpending = false
            throw WalletLinkError.staleAuthorityRejected("Explicit operator confirmation of the displayed challenge is required before proving.")
        }
        guard snapshot.pairingId == challenge.pairingId,
              snapshot.requestId == challenge.requestId,
              snapshot.nonce == challenge.nonce,
              snapshot.walletAddress == challenge.walletAddress,
              snapshot.expectedOrigin == challenge.origin,
              snapshot.challengeExpiresAtMs == challenge.expiresAtMs else {
            invalidateDisplayedChallenge(reason: "Displayed challenge snapshot mismatch; failing closed.")
            throw WalletLinkError.staleAuthorityRejected("Displayed challenge snapshot does not match currently displayed challenge.")
        }
        // Consume snapshot & reset confirmation BEFORE any suspension point (await)!
        isProofInFlight = true
        displayedSnapshot = nil
        userConfirmedNonSpending = false
        defer { isProofInFlight = false }

        _ = try await requireFreshOperatorSession()
        let result = try await hostCoordinator.approveAndProve(
            for: rec,
            displayedChallenge: snapshot,
            walletPassphrase: walletPassphrase
        )
        activeRecord = result.record
        displayedChallenge = nil
        displayedServerSigningMessage = nil
        statusBanner = "Non-spending ownership proof submitted cleanly (status: \(result.record.state.rawValue))."
        return result
    }

    @discardableResult
    public func fetchValidatedPreview(
        requestId: String,
        participantRole: TradePreviewParticipantRole = .maker
    ) async throws -> ValidatedTradePreview {
        _ = try await requireFreshOperatorSession()
        guard let rec = activeRecord else {
            throw WalletLinkError.staleAuthorityRejected("Start and approve pairing before fetching trade preview.")
        }
        let preview = try await hostCoordinator.fetchValidatedPreview(
            for: rec,
            requestId: requestId,
            participantRole: participantRole,
            expectedBTCChainInstanceId: btcChainInstanceId
        )
        validatedPreview = preview
        statusBanner = "Validated read-only trade preview loaded."
        return preview
    }

    @discardableResult
    public func revokePairing() async throws -> WalletLinkPairingRecord {
        guard let rec = activeRecord else {
            throw WalletLinkError.staleAuthorityRejected("No active pairing record to revoke.")
        }
        invalidateDisplayedChallenge()
        validatedPreview = nil
        let (revoked, _) = try await hostCoordinator.revokePairing(for: rec)
        activeRecord = revoked
        statusBanner = "Pairing revoked unilaterally."
        return revoked
    }
}
