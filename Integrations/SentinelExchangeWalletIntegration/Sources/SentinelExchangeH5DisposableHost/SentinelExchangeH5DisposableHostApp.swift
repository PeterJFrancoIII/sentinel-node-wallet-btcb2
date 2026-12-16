import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration
import SentinelExchangeWalletIntegrationUI

/// Separate non-shipping disposable H5 qualification executable (`INT-04ZW` W1/W2).
///
/// Strict launch admission invariants (all fail closed BEFORE any network operation):
/// - Trusted operator/launcher independently reads back canonical H3 PASS and Architect H5 release from SCM,
///   then supplies a `0600` non-symlink local release descriptor (`SENTINEL_H5_RELEASE_DESCRIPTOR_PATH`, zero secrets)
///   binding exact Exchange/Wallet commits, running executable SHA-256, manifest/CA SHA-256, exact ledger heights/anchors,
///   isolated Wallet RPC/P2P ports disjoint from Exchange `28643-28646`, and a fresh empty disposable root.
/// - Atomically consumes the single `attempt_id` in `SENTINEL_H5_ATTEMPT_LEDGER_DIR` via `O_CREAT | O_EXCL` before any network call.
/// - Loads disposable Knots RPC credentials strictly from a `0600` non-symlink file (`SENTINEL_H5_RPC_CREDS_FILE`, `user:pass` / `.cookie`),
///   never from process environment variables and never logged.
/// - Authenticates via existing core `WalletAuthCoordinator.login` and drives the full UI workflow through
///   `H5DisposableHostController` + `WalletLinkSheetView` + `TradePreviewSheetView(validatedPreview:)`.
@main
struct SentinelExchangeH5DisposableHostApp: App {
    private let startupResult: Result<H5DisposableHostController, Error>

    init() {
        self.startupResult = Self.bootstrapFromProtectedAdmission()
    }

    var body: some Scene {
        WindowGroup("Sentinel H5 Disposable Qualification Host (Non-Shipping)") {
            switch startupResult {
            case .failure(let err):
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sentinel H5 Disposable Qualification Host (Non-Shipping)")
                        .font(.title3).bold()
                    Text("REGTEST QUALIFICATION ONLY — NO TRANSACTION SIGNING / NO SPENDING / NO BROADCAST / NO PRODUCTION DATA")
                        .font(.caption).bold().foregroundColor(.orange)
                    Text("STARTUP DENIED (FAIL-CLOSED): \(err.localizedDescription)")
                        .foregroundColor(.red)
                        .font(.callout)
                }
                .padding(20)
                .frame(minWidth: 620, minHeight: 220)
            case .success(let controller):
                H5DisposableHostRootView(controller: controller)
            }
        }
    }

    @MainActor
    private static func bootstrapFromProtectedAdmission() -> Result<H5DisposableHostController, Error> {
        let env = ProcessInfo.processInfo.environment
        func req(_ key: String) throws -> String {
            guard let v = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
                throw WalletLinkError.unauthenticated("Missing required H5 launch admission variable '\(key)'.")
            }
            return v
        }
        do {
            let descriptorURL = URL(fileURLWithPath: try req("SENTINEL_H5_RELEASE_DESCRIPTOR_PATH"))
            let rpcCredsURL = URL(fileURLWithPath: try req("SENTINEL_H5_RPC_CREDS_FILE"))

            let executableURL: URL
            if let bundleExec = Bundle.main.executableURL {
                executableURL = bundleExec
            } else {
                executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            }

            let (manifest, freshRoot) = try H5LaunchAdmissionGate.admitAndConsumeSingleAttempt(
                descriptorURL: descriptorURL,
                executableURL: executableURL
            )
            let rpcCreds = try H5RPCCredentialLoader.loadFromProtectedFile(at: rpcCredsURL)

            let composition = try H5DisposableNativeTestHostComposition(
                manifest: manifest,
                disposableDataDirectory: freshRoot,
                disposableRPCUser: rpcCreds.user,
                disposableRPCPassword: rpcCreds.password
            )
            return .success(H5DisposableHostController(composition: composition))
        } catch {
            return .failure(error)
        }
    }
}

private struct H5DisposableHostRootView: View {
    @ObservedObject var controller: H5DisposableHostController

    @State private var operatorPassword: String = ""
    @State private var operatorTOTP: String = ""
    @State private var walletPassphrase: String = ""
    @State private var previewRequestId: String = "req_h5_preview_0001"
    @State private var showWalletLinkSheet: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sentinel H5 Disposable Qualification Host (Non-Shipping)")
                .font(.title3).bold()
            Text("REGTEST QUALIFICATION ONLY — NO TRANSACTION SIGNING / NO SPENDING / NO BROADCAST / NO PRODUCTION DATA")
                .font(.caption).bold().foregroundColor(.orange)

            if let manifest = controller.composition?.manifest {
                Text("Attempt: \(manifest.attemptId) | Release: \(manifest.architectH5ReleaseMsgId) | H3: \(manifest.h3PassMsgId)")
                    .font(.caption)
                Text("Origin: \(manifest.trustedHTTPSOrigin) | BTCB2 Anchor: \(manifest.btcb2ChainInstanceId.prefix(16))… | Ports: RPC \(manifest.localKnotsRPCPort) / P2P \(manifest.localKnotsP2PPort)")
                    .font(.caption).foregroundColor(.secondary)
            }

            if case .pristineUnenrolled = controller.durableAuthState {
                GroupBox("1. First-Run Isolated Disposable Operator Enrollment (Core WalletAuthCoordinator)") {
                    VStack(alignment: .leading, spacing: 8) {
                        if let provisioned = controller.pendingEnrollmentProvisioning {
                            Text("Provision TOTP in authenticator app (secret & OTPAuth URI held in memory only; never logged):")
                                .font(.caption2).foregroundColor(.secondary)
                            Text("Secret: \(provisioned.secretBase32)")
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            HStack {
                                SecureField("Strong Disposable Password", text: $operatorPassword)
                                TextField("TOTP (6 digits)", text: $operatorTOTP)
                                    .frame(width: 110)
                                Button("Enroll & Unlock") {
                                    Task {
                                        _ = try? await controller.completeFirstRunEnrollment(password: operatorPassword, totpCode: operatorTOTP)
                                        operatorPassword = ""
                                        operatorTOTP = ""
                                    }
                                }
                            }
                        } else {
                            Button("Generate Isolated Enrollment TOTP Secret") {
                                Task {
                                    _ = try? await controller.beginFirstRunEnrollment()
                                }
                            }
                        }
                    }
                }
            } else {
                GroupBox("1. Disposable Operator Login (Core WalletAuthCoordinator)") {
                    HStack {
                        SecureField("Disposable Password", text: $operatorPassword)
                        TextField("TOTP (6 digits)", text: $operatorTOTP)
                            .frame(width: 110)
                        Button("Login") {
                            Task {
                                _ = try? await controller.login(password: operatorPassword, totpCode: operatorTOTP)
                                operatorPassword = ""
                                operatorTOTP = ""
                            }
                        }
                        if controller.isAuthenticated {
                            Button("Logout") {
                                Task {
                                    await controller.logout()
                                    walletPassphrase = ""
                                }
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
                            .disabled(!controller.isAuthenticated)
                        TextField("Preview Request ID", text: $previewRequestId)
                            .frame(width: 180)
                        Button("Fetch Validated Preview") {
                            Task {
                                _ = try? await controller.fetchValidatedPreview(
                                    requestId: previewRequestId,
                                    participantRole: .maker
                                )
                            }
                        }
                        .disabled(!controller.isAuthenticated || controller.activeRecord == nil)
                    }
                }
            }

            Text("Status: \(controller.statusBanner)").font(.caption)
            if let err = controller.lastErrorMessage {
                Text("Error: \(err)").font(.caption).foregroundColor(.red)
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 340)
        .sheet(isPresented: $showWalletLinkSheet, onDismiss: {
            controller.cancelDisplayedChallenge()
        }) {
            if let manifest = controller.composition?.manifest {
                WalletLinkSheetView(
                    ownerUsername: manifest.disposableOperatorUsername,
                    walletName: manifest.disposableWalletName,
                    selectedAddress: manifest.disposableWalletAddress,
                    trustedOrigin: manifest.trustedHTTPSOrigin,
                    checkpointHeight: manifest.btcb2CheckpointHeight,
                    chainInstanceId: manifest.btcb2ChainInstanceId,
                    isOperatorAuthenticated: controller.isAuthenticated,
                    initialRecord: controller.activeRecord,
                    displayedChallenge: controller.displayedChallenge,
                    userConfirmedNonSpending: $controller.userConfirmedNonSpending,
                    onStartPairing: {
                        try await controller.startPairing()
                    },
                    onRefreshStatus: { _ in
                        try await controller.refreshStatus()
                    },
                    onConfirmDisplayedChallenge: {
                        _ = try await controller.confirmDisplayedChallengeNonSpending()
                    },
                    onCancelDisplayedChallenge: {
                        controller.cancelDisplayedChallenge()
                    },
                    onApproveAndProve: { _ in
                        let res = try await controller.approveAndProve(walletPassphrase: walletPassphrase)
                        walletPassphrase = ""
                        return res.record
                    },
                    onRevokePairing: { _ in
                        try await controller.revokePairing()
                    }
                )
            }
        }
        .sheet(item: Binding(
            get: { controller.validatedPreview.map { PreviewSheetItem(preview: $0) } },
            set: { _ in }
        )) { item in
            TradePreviewSheetView(validatedPreview: item.preview)
        }
    }
}

private struct PreviewSheetItem: Identifiable {
    let preview: ValidatedTradePreview
    var id: String { preview.displayModel.requestId + ":" + preview.displayModel.intentSHA256 }
}
