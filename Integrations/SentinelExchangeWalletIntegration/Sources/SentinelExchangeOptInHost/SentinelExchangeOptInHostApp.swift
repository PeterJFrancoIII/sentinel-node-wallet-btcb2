import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration
import SentinelExchangeWalletIntegrationUI

/// Minimal separately built opt-in Exchange-Wallet host executable (`INT-04VW` W1/W2).
/// Delegates all workflow operations to `SentinelExchangeOptInHostCoordinator.makeOfflineShippingHost()`
/// (real `CoreWalletAuthSessionProvider`, real `SystemDeviceOwnerProofAuthorizer`, offline fail-closed transport).
@main
struct SentinelExchangeOptInHostApp: App {
    private let coordinator: SentinelExchangeOptInHostCoordinator? = try? SentinelExchangeOptInHostCoordinator.makeOfflineShippingHost()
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

                Text("Session Provider: CoreWalletAuthSessionProvider | Authorizer: SystemDeviceOwnerProofAuthorizer (zero mock bypass).")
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
                    Button("Open Pinned INT-03 Golden Fixture (Fixture Clock)") {
                        do {
                            let fixtureURL: URL
                            if let envPath = ProcessInfo.processInfo.environment["SENTINEL_INT03_FIXTURE_PATH"], !envPath.isEmpty {
                                fixtureURL = URL(fileURLWithPath: envPath)
                            } else if let bundled = Bundle.main.url(forResource: "int03_trade_preview_v1_golden_fixture", withExtension: "json") {
                                fixtureURL = bundled
                            } else {
                                throw TradePreviewError.malformedJSON("Pinned INT-03 fixture not configured (set SENTINEL_INT03_FIXTURE_PATH or bundle resource).")
                            }
                            validatedFixturePreview = try SentinelExchangeOptInHostCoordinator.loadPinnedINT03GoldenFixturePreview(
                                fixtureURL: fixtureURL,
                                overrideNowMs: 1_765_700_000_000
                            )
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
                if let coordinator {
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
                        onApproveAndProve: { _ in
                            throw WalletLinkError.unauthenticated("Default offline fixture host disables live proof signing; use H5DisposableNativeTestHostComposition only after H3 PASS and Architect H5 release.")
                        },
                        onRevokePairing: { rec in
                            let (revoked, _) = try await coordinator.revokePairing(for: rec)
                            return revoked
                        }
                    )
                } else {
                    Text("Coordinator unavailable.")
                        .padding(20)
                }
            }
            .sheet(item: Binding(
                get: { validatedFixturePreview.map { IdentifiablePreview(value: $0) } },
                set: { if $0 == nil { validatedFixturePreview = nil } }
            )) { item in
                TradePreviewSheetView(
                    validatedPreview: item.value,
                    fixtureClockNotice: "PINNED INT-03 GOLDEN FIXTURE (SHA256 a60dae0b...) — FIXTURE CLOCK DEMO; REAL WALL CLOCK REJECTS HISTORICAL FIXTURE"
                )
            }
        }
    }

    private struct IdentifiablePreview: Identifiable {
        let id = UUID()
        let value: ValidatedTradePreview
    }
}
