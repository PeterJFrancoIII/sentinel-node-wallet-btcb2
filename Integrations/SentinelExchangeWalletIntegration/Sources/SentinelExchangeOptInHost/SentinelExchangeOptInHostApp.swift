import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration
import SentinelExchangeWalletIntegrationUI

/// Typed optional host workflow coordinator (`INT-04UW` W1).
/// Wires `WalletLinkSheetView` callbacks strictly to typed `WalletLinkClient`, `WalletLinkPairingStore`,
/// `WalletOwnershipProofService` (with real `SystemDeviceOwnerProofAuthorizer`), and `ValidatedTradePreview.decodeAndValidate`.
/// In offline fixture-only mode (default), transport is blocked fail-closed (zero network/node launch).
final class SentinelExchangeOptInHostCoordinator: ObservableObject {
    let trustedOrigin = "https://127.0.0.1:8443"
    let ownerUsername = "fixture-operator"
    let walletName = "fixture-regtest-wallet"
    let selectedAddress = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"
    let accountRef = "acctref_maker_synth_0001"
    let checkpointHeight = 101
    let btcb2ChainInstanceId = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    let btcChainInstanceId = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
    let activeSessionId = UUID()
    let realAuthorizer = SystemDeviceOwnerProofAuthorizer()

    private let client: WalletLinkClient?
    private let pairingStore: WalletLinkPairingStore?
    private let proofService: WalletOwnershipProofService?
    private let previewIdempotencyCache = TradePreviewIdempotencyCache()

    /// Offline-only URLProtocol that fails closed on any network attempt (zero network egress in fixture mode).
    private final class OfflineFailClosedURLProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            client?.urlProtocol(
                self,
                didFailWithError: WalletLinkError.networkUnavailable("Opt-in host is in offline fixture-only mode; live network transport disabled.")
            )
        }
        override func stopLoading() {}
    }

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [OfflineFailClosedURLProtocol.self]
        let offlineSession = URLSession(configuration: cfg)
        self.client = try? WalletLinkClient(trustedOrigins: [trustedOrigin], urlSession: offlineSession)
        let disposableDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sentinel-optin-host-fixture-\(UUID().uuidString)")
        self.pairingStore = try? WalletLinkPairingStore(storageDirectory: disposableDir)
        if let cp = try? WalletLinkChainCheckpoint(checkpointHeight: checkpointHeight, chainInstanceId: btcb2ChainInstanceId) {
            let offlineRPC = BitcoinRPCClient(
                host: "127.0.0.1",
                port: 1,
                user: "offline",
                password: "offline",
                urlSession: offlineSession,
                isBroadcastRestricted: true
            )
            // Production initializer strictly binds SystemDeviceOwnerProofAuthorizer + real wall clock.
            self.proofService = WalletOwnershipProofService(rpcClient: offlineRPC, checkpoint: cp)
        } else {
            self.proofService = nil
        }
    }

    func startPairing() async throws -> WalletLinkPairingRecord {
        guard let client else {
            throw WalletLinkError.networkUnavailable("WalletLinkClient unavailable.")
        }
        let req = WalletLinkStartRequest(
            chainInstanceId: btcb2ChainInstanceId,
            walletAddress: selectedAddress
        )
        _ = try await client.startPairing(origin: trustedOrigin, request: req)
        throw WalletLinkError.networkUnavailable("Offline fixture host does not execute live pairing.")
    }

    func refreshStatus(for record: WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord {
        guard let client else {
            throw WalletLinkError.networkUnavailable("WalletLinkClient unavailable.")
        }
        _ = try await client.pollStatus(origin: trustedOrigin, pairingId: record.pairingId, deviceCredential: "")
        return record
    }

    func approveAndProve(for record: WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord {
        guard let client, let pairingStore, let proofService else {
            throw WalletLinkError.unauthenticated("Optional host proof service requires live authorized session and local node.")
        }
        let statusResp = try await client.pollStatus(origin: trustedOrigin, pairingId: record.pairingId, deviceCredential: "")
        guard let challenge = statusResp.challenge else {
            throw WalletLinkError.invalidChallengeField("No active challenge returned by Exchange status.")
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let exactMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(
            statusResp.signingMessage,
            against: challenge
        )
        let consent = OwnershipProofConsent(
            sessionId: activeSessionId,
            pairingId: record.pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce,
            address: record.address,
            expectedOrigin: trustedOrigin,
            ownerUsername: ownerUsername,
            walletName: walletName,
            canonicalSigningMessage: exactMsg,
            approvedAtMs: nowMs,
            expiresAtMs: challenge.expiresAtMs,
            operatorConfirmedNonSpending: true
        )
        _ = try await proofService.generateNonSpendingOwnershipProof(
            challenge: challenge,
            consent: consent,
            activeSessionId: activeSessionId,
            activeSessionExpiresAtMs: nowMs + 60_000,
            serverSigningMessage: statusResp.signingMessage,
            expectedOrigin: trustedOrigin,
            expectedPairingId: record.pairingId,
            walletName: walletName,
            ownerUsername: ownerUsername,
            walletPassphrase: "",
            pairingStore: pairingStore
        )
        return record
    }

    func revokePairing(for record: WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord {
        guard let pairingStore else {
            throw WalletLinkError.storageError("Pairing store unavailable.")
        }
        return try pairingStore.revokeLocally(
            pairingId: record.pairingId,
            ownerUsername: ownerUsername,
            walletName: walletName
        )
    }

    /// Runs an actual raw synthetic JSON envelope through `ValidatedTradePreview.decodeAndValidate(...)`
    /// with an explicit fixed fixture clock (`1_765_700_000_000`) for offline UI demonstration.
    /// Real wall clock rejects this historical fixture as expired.
    func loadValidatedFixturePreview() throws -> ValidatedTradePreview {
        let fixtureNowMs: Int64 = 1_765_700_000_000
        let rawEnvelopeJSON = """
        {
          "protocol": "sentinel-trade-preview/v1",
          "operation": "trade.preview",
          "mode": "REGTEST_FIXTURE_ONLY",
          "authoritative": false,
          "proof_profile_ratified": false,
          "trading_enabled": false,
          "origin": "\(trustedOrigin)",
          "pairing_id": "pair_fixture_int04uw",
          "account_ref": "\(accountRef)",
          "request_id": "req_fixture_int04uw",
          "participant_role": "MAKER",
          "btcb2_chain_instance_id": "\(btcb2ChainInstanceId)",
          "btc_chain_instance_id": "\(btcChainInstanceId)",
          "btc_verification_available": false,
          "independent_btc_wallet_required": true,
          "issued_at_ms": 1765699990000,
          "expires_at_ms": 1765700060000,
          "intent_sha256": "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652",
          "intent": {
            "authorized_btc_funder_spks": ["0014751e76e8199196d454941c45d1b3a323f1433bd6"],
            "authorized_btcb2_funder_spks": ["0014fc7250a211deddc70ee5a2738de5f07817351cef"],
            "btc_claim_dest_addr": "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw",
            "btc_claim_pubkey_hex": "02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5",
            "btc_expected_deadline_unix_s": 1765706400,
            "btc_max_fee_cumulative_sats": 3000,
            "btc_max_fee_per_phase_sats": 1500,
            "btc_recovery_reserve_sats": 2000,
            "btc_refund_dest_addr": "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
            "btc_refund_locktime_blocks": 180,
            "btc_refund_pubkey_hex": "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            "btcb2_claim_dest_addr": "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
            "btcb2_claim_pubkey_hex": "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            "btcb2_expected_deadline_unix_s": 1765710000,
            "btcb2_max_fee_cumulative_sats": 3000,
            "btcb2_max_fee_per_phase_sats": 1500,
            "btcb2_recovery_reserve_sats": 2000,
            "btcb2_refund_dest_addr": "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw",
            "btcb2_refund_locktime_blocks": 250,
            "btcb2_refund_pubkey_hex": "02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5",
            "hashlock_hex": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "maker_id": "acctref_maker_synth_0001",
            "market_id": "BTCB2-BTC",
            "policy_version": "SENTINEL_HTLC_INTENT_POLICY_V1",
            "qty": { "base_atomic": 50000000, "price_ticks": 1000, "qty_lots": 5, "quote_atomic": 5000 },
            "settlement_id": "synth-settle-int03-0001",
            "taker_id": "acctref_taker_synth_0002",
            "version": 1
          }
        }
        """
        return try ValidatedTradePreview.decodeAndValidate(
            rawData: Data(rawEnvelopeJSON.utf8),
            expectedRequestId: "req_fixture_int04uw",
            expectedOrigin: trustedOrigin,
            expectedPairingId: "pair_fixture_int04uw",
            expectedAccountRef: accountRef,
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: btcb2ChainInstanceId,
            expectedBTCChainInstanceId: btcChainInstanceId,
            idempotencyCache: previewIdempotencyCache,
            nowMs: fixtureNowMs
        )
    }
}

/// Minimal separately built opt-in Exchange-Wallet host executable (`INT-04UW` W1).
@main
struct SentinelExchangeOptInHostApp: App {
    @StateObject private var coordinator = SentinelExchangeOptInHostCoordinator()
    @State private var activationStatus: String = "Idle (Offline Fixture-Only Mode — Zero Network / Zero Node Launch)"
    @State private var showWalletLinkSheet: Bool = false
    @State private var validatedFixturePreview: ValidatedTradePreview?
    @State private var previewError: String?

    var body: some Scene {
        WindowGroup("Sentinel Exchange Opt-In Host (Fixture Only)") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Sentinel Exchange Opt-In Integration Host")
                    .font(.title2)
                    .bold()

                Text("FIXTURE-ONLY OFFLINE HOST — NO NETWORK / NO NODE LAUNCH / NO SIGNING / NO BROADCAST")
                    .font(.caption)
                    .bold()
                    .foregroundColor(.orange)

                Text("Authorizer: \(String(describing: type(of: coordinator.realAuthorizer))) (real OS device-owner consent; zero mock bypass).")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text("Activation Status: \(activationStatus)")
                    .font(.caption)

                if let previewError {
                    Text("Preview Validation Error: \(previewError)")
                        .font(.caption)
                        .foregroundColor(.red)
                }

                HStack(spacing: 12) {
                    Button("Open Wallet-Link Sheet (Wired Coordinator)") {
                        showWalletLinkSheet = true
                    }
                    Button("Open Trade Preview Sheet (Validated Fixture)") {
                        do {
                            validatedFixturePreview = try coordinator.loadValidatedFixturePreview()
                            previewError = nil
                        } catch {
                            validatedFixturePreview = nil
                            previewError = error.localizedDescription
                        }
                    }
                }
            }
            .padding(20)
            .frame(minWidth: 540, minHeight: 230)
            .onOpenURL { url in
                if (try? WalletLinkActivationURL.validateActivationOnly(url)) != nil {
                    activationStatus = "Validated activation-only URL (\(url.absoluteString))"
                    showWalletLinkSheet = true
                } else {
                    activationStatus = "Rejected non-compliant activation URL"
                }
            }
            .sheet(isPresented: $showWalletLinkSheet) {
                WalletLinkSheetView(
                    ownerUsername: coordinator.ownerUsername,
                    walletName: coordinator.walletName,
                    selectedAddress: coordinator.selectedAddress,
                    trustedOrigin: coordinator.trustedOrigin,
                    checkpointHeight: coordinator.checkpointHeight,
                    chainInstanceId: coordinator.btcb2ChainInstanceId,
                    isOperatorAuthenticated: false,
                    onStartPairing: { try await coordinator.startPairing() },
                    onRefreshStatus: { try await coordinator.refreshStatus(for: $0) },
                    onApproveAndProve: { try await coordinator.approveAndProve(for: $0) },
                    onRevokePairing: { try await coordinator.revokePairing(for: $0) }
                )
            }
            .sheet(item: Binding(
                get: { validatedFixturePreview.map { IdentifiablePreview(value: $0) } },
                set: { if $0 == nil { validatedFixturePreview = nil } }
            )) { item in
                TradePreviewSheetView(
                    validatedPreview: item.value,
                    fixtureClockNotice: "FIXTURE CLOCK DEMO (2025-12-14) — REAL WALL CLOCK REJECTS HISTORICAL FIXTURE"
                )
            }
        }
    }

    private struct IdentifiablePreview: Identifiable {
        let id = UUID()
        let value: ValidatedTradePreview
    }
}
