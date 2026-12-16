import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration
import SentinelExchangeWalletIntegrationUI

/// Separate non-shipping disposable H5 qualification executable (`INT-04YW` W1).
///
/// Strict launch invariants (all fail closed if absent or mismatched):
/// - Requires recorded Architect H5 release ID (`SENTINEL_H5_ARCHITECT_RELEASE_MSG_ID=MSG:...`)
/// - Loads & SHA-256 verifies Exchange's sanitized manifest (`SENTINEL_H5_MANIFEST_PATH` + `SENTINEL_H5_MANIFEST_SHA256`)
/// - Loads & SHA-256 verifies pinned X.509 test CA DER (`SENTINEL_H5_CA_DER_PATH` + `SENTINEL_H5_CA_DER_SHA256`)
/// - Uses fresh isolated `SENTINEL_H5_DISPOSABLE_DIR` and Wallet RPC port disjoint from Exchange `28643-28646`
/// - Authenticates via existing core `WalletAuthCoordinator.login(username:password:totpCode:)`
/// - Wires `WalletLinkSheetView`, explicit displayed-challenge confirmation (`DisplayedChallengeConsentSnapshot`),
///   and `TradePreviewSheetView(validatedPreview:)` to `H5DisposableNativeTestHostComposition`
/// - Never logs credentials, never touches production data, never signs transactions or broadcasts.
@main
struct SentinelExchangeH5DisposableHostApp: App {
    private let startupResult: Result<H5DisposableNativeTestHostComposition, Error>

    @State private var operatorPassword: String = ""
    @State private var operatorTOTP: String = ""
    @State private var walletPassphrase: String = ""
    @State private var previewRequestId: String = "req_h5_preview_0001"
    @State private var isAuthenticated: Bool = false
    @State private var statusBanner: String = "Awaiting local disposable operator login via WalletAuthCoordinator."
    @State private var activeRecord: WalletLinkPairingRecord?
    @State private var pendingDisplayedChallenge: DisplayedChallengeConsentSnapshot?
    @State private var validatedPreview: ValidatedTradePreview?
    @State private var showWalletLinkSheet: Bool = false

    init() {
        self.startupResult = Self.bootstrapFromEnvironment()
    }

    var body: some Scene {
        WindowGroup("Sentinel H5 Disposable Qualification Host (Non-Shipping)") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sentinel H5 Disposable Qualification Host (Non-Shipping)")
                    .font(.title3).bold()
                Text("REGTEST QUALIFICATION ONLY — NO TRANSACTION SIGNING / NO SPENDING / NO BROADCAST / NO PRODUCTION DATA")
                    .font(.caption).bold().foregroundColor(.orange)

                switch startupResult {
                case .failure(let err):
                    Text("STARTUP DENIED (FAIL-CLOSED): \(err.localizedDescription)")
                        .foregroundColor(.red)
                        .font(.callout)
                case .success(let comp):
                    Text("Attempt: \(comp.manifest.attemptId) | Release: \(comp.manifest.architectH5ReleaseMsgId)")
                        .font(.caption)
                    Text("Origin: \(comp.manifest.trustedHTTPSOrigin) | BTCB2 Anchor: \(comp.manifest.btcb2ChainInstanceId.prefix(16))…")
                        .font(.caption).foregroundColor(.secondary)

                    GroupBox("1. Disposable Operator Login (Core WalletAuthCoordinator)") {
                        HStack {
                            SecureField("Disposable Password", text: $operatorPassword)
                            TextField("TOTP (6 digits)", text: $operatorTOTP)
                                .frame(width: 110)
                            Button("Login") {
                                Task {
                                    do {
                                        _ = try await comp.authCoordinator.login(
                                            username: comp.manifest.disposableOperatorUsername,
                                            password: operatorPassword,
                                            totpCode: operatorTOTP
                                        )
                                        isAuthenticated = await comp.sessionProvider.currentActiveSession() != nil
                                        statusBanner = "Authenticated disposable operator session via core WalletAuthCoordinator."
                                    } catch {
                                        isAuthenticated = false
                                        statusBanner = "Login failed closed: \(error.localizedDescription)"
                                    }
                                }
                            }
                        }
                    }

                    GroupBox("2. Wallet-Link & Validated Read-Only Preview") {
                        VStack(alignment: .leading, spacing: 8) {
                            SecureField("Disposable Wallet Passphrase (for BIP-322 ownership message only)", text: $walletPassphrase)
                            HStack(spacing: 10) {
                                Button("Open Wallet-Link Sheet") { showWalletLinkSheet = true }
                                    .disabled(!isAuthenticated)
                                TextField("Preview Request ID", text: $previewRequestId)
                                    .frame(width: 180)
                                Button("Fetch Validated Preview") {
                                    Task {
                                        guard let rec = activeRecord else {
                                            statusBanner = "Start and approve pairing before fetching trade preview."
                                            return
                                        }
                                        do {
                                            validatedPreview = try await comp.hostCoordinator.fetchValidatedPreview(
                                                for: rec,
                                                requestId: previewRequestId,
                                                participantRole: .maker,
                                                expectedBTCChainInstanceId: comp.manifest.btcChainInstanceId
                                            )
                                            statusBanner = "Validated read-only trade preview loaded."
                                        } catch {
                                            validatedPreview = nil
                                            statusBanner = "Preview rejected fail-closed: \(error.localizedDescription)"
                                        }
                                    }
                                }
                                .disabled(!isAuthenticated || activeRecord == nil)
                            }
                        }
                    }

                    Text("Status: \(statusBanner)").font(.caption)
                }
            }
            .padding(20)
            .frame(minWidth: 620, minHeight: 320)
            .sheet(isPresented: $showWalletLinkSheet) {
                if case .success(let comp) = startupResult {
                    WalletLinkSheetView(
                        ownerUsername: comp.manifest.disposableOperatorUsername,
                        walletName: comp.manifest.disposableWalletName,
                        selectedAddress: comp.manifest.disposableWalletAddress,
                        trustedOrigin: comp.manifest.trustedHTTPSOrigin,
                        checkpointHeight: comp.manifest.btcb2CheckpointHeight,
                        chainInstanceId: comp.manifest.btcb2ChainInstanceId,
                        isOperatorAuthenticated: isAuthenticated,
                        initialRecord: activeRecord,
                        onStartPairing: {
                            let rec = try await comp.hostCoordinator.startPairing()
                            activeRecord = rec
                            return rec
                        },
                        onRefreshStatus: { rec in
                            let updated = try await comp.hostCoordinator.refreshStatus(for: rec)
                            activeRecord = updated
                            return updated
                        },
                        onApproveAndProve: { rec in
                            guard let displayed = pendingDisplayedChallenge else {
                                throw WalletLinkError.staleAuthorityRejected(
                                    "Explicit displayed challenge snapshot required before approving ownership proof."
                                )
                            }
                            let (updated, _) = try await comp.hostCoordinator.approveAndProve(
                                for: rec,
                                displayedChallenge: displayed,
                                walletPassphrase: walletPassphrase
                            )
                            activeRecord = updated
                            return updated
                        },
                        onRevokePairing: { rec in
                            let (revoked, _) = try await comp.hostCoordinator.revokePairing(for: rec)
                            activeRecord = revoked
                            return revoked
                        }
                    )
                }
            }
            .sheet(item: Binding(
                get: { validatedPreview.map { IdentifiablePreview(value: $0) } },
                set: { if $0 == nil { validatedPreview = nil } }
            )) { item in
                TradePreviewSheetView(validatedPreview: item.value)
            }
        }
    }

    private struct IdentifiablePreview: Identifiable {
        let id = UUID()
        let value: ValidatedTradePreview
    }

    private static func bootstrapFromEnvironment() -> Result<H5DisposableNativeTestHostComposition, Error> {
        let env = ProcessInfo.processInfo.environment
        func reqEnv(_ k: String) throws -> String {
            guard let v = env[k], !v.isEmpty else {
                throw WalletLinkError.unauthenticated("Missing required H5 launch variable '\(k)'.")
            }
            return v
        }
        do {
            let releaseMsg = try reqEnv("SENTINEL_H5_ARCHITECT_RELEASE_MSG_ID")
            let attemptId = try reqEnv("SENTINEL_H5_ATTEMPT_ID")
            let manifestPath = try reqEnv("SENTINEL_H5_MANIFEST_PATH")
            let manifestSHA = try reqEnv("SENTINEL_H5_MANIFEST_SHA256")
            let caPath = try reqEnv("SENTINEL_H5_CA_DER_PATH")
            let caSHA = try reqEnv("SENTINEL_H5_CA_DER_SHA256")
            let disposableDirPath = try reqEnv("SENTINEL_H5_DISPOSABLE_DIR")
            let rpcPortStr = try reqEnv("SENTINEL_H5_WALLET_RPC_PORT")
            guard let rpcPort = Int(rpcPortStr) else {
                throw WalletLinkError.invalidChallengeField("Invalid SENTINEL_H5_WALLET_RPC_PORT.")
            }
            let opUser = try reqEnv("SENTINEL_H5_DISPOSABLE_USER")
            let walletName = try reqEnv("SENTINEL_H5_DISPOSABLE_WALLET")
            let walletAddr = try reqEnv("SENTINEL_H5_DISPOSABLE_ADDRESS")
            let rpcUser = try reqEnv("SENTINEL_H5_RPC_USER")
            let rpcPass = try reqEnv("SENTINEL_H5_RPC_PASS")

            let manifest = try H5ExchangeSanitizedManifestLoader.loadAndVerify(
                architectH5ReleaseMsgId: releaseMsg,
                expectedAttemptId: attemptId,
                manifestURL: URL(fileURLWithPath: manifestPath),
                expectedManifestSHA256Hex: manifestSHA,
                caDERURL: URL(fileURLWithPath: caPath),
                expectedCADERSHA256Hex: caSHA,
                disposableOperatorUsername: opUser,
                disposableWalletName: walletName,
                disposableWalletAddress: walletAddr,
                localKnotsRPCPort: rpcPort
            )
            let comp = try H5DisposableNativeTestHostComposition(
                manifest: manifest,
                disposableDataDirectory: URL(fileURLWithPath: disposableDirPath),
                disposableRPCUser: rpcUser,
                disposableRPCPassword: rpcPass
            )
            return .success(comp)
        } catch {
            return .failure(error)
        }
    }
}
