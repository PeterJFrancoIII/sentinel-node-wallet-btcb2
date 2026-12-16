import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration
import SentinelExchangeWalletIntegrationUI

/// Minimal separately built opt-in Exchange-Wallet host executable (`INT-04TW` W2).
///
/// Architectural invariants:
/// - Separate output identity (`SentinelExchangeOptInHost`) living strictly under `Integrations/`.
/// - Never duplicates standalone `NodePocketApp`, key management, node lifecycle, production data, or release config.
/// - Fixture-only offline UI demonstration right now: ZERO network requests, ZERO node startup, ZERO signing/broadcast.
/// - Enforces real `SystemDeviceOwnerProofAuthorizer` (ZERO mock approval exposed in release or host builds).
@main
struct SentinelExchangeOptInHostApp: App {
    @State private var activationStatus: String = "Idle (Opt-In Fixture Preview Mode — Zero Network / Zero Node Launch)"
    @State private var showWalletLinkSheet: Bool = false
    @State private var showTradePreviewSheet: Bool = false

    private let fixtureOrigin = "https://127.0.0.1:8443"
    private let fixtureAddress = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"
    private let fixtureCheckpointHeight = 101
    private let fixtureChainInstanceId = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    private let realAuthorizer = SystemDeviceOwnerProofAuthorizer()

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

                Text("Authorizer: \(String(describing: type(of: realAuthorizer))) (real OS device-owner consent required; zero mock bypass).")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text("Activation Status: \(activationStatus)")
                    .font(.caption)

                HStack(spacing: 12) {
                    Button("Open Wallet-Link Sheet (Fixture)") {
                        showWalletLinkSheet = true
                    }
                    Button("Open Trade Preview Sheet (Validated Fixture)") {
                        showTradePreviewSheet = true
                    }
                }
            }
            .padding(20)
            .frame(minWidth: 520, minHeight: 220)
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
                    ownerUsername: "fixture-operator",
                    walletName: "fixture-regtest-wallet",
                    selectedAddress: fixtureAddress,
                    trustedOrigin: fixtureOrigin,
                    checkpointHeight: fixtureCheckpointHeight,
                    chainInstanceId: fixtureChainInstanceId,
                    isOperatorAuthenticated: false
                )
            }
            .sheet(isPresented: $showTradePreviewSheet) {
                if let validated = Self.fixtureValidatedDisplayModel() {
                    TradePreviewSheetView(preview: validated)
                } else {
                    Text("Fixture validation failed closed.")
                        .padding(20)
                }
            }
        }
    }

    private static func fixtureValidatedDisplayModel() -> TradePreviewDisplayModel? {
        TradePreviewDisplayModel(
            requestId: "req_fixture_int04tw",
            pairingId: "pair_fixture_int04tw",
            accountRef: "acctref_maker_fixture",
            origin: "https://127.0.0.1:8443",
            participantRole: .maker,
            btcb2ChainInstanceId: "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b",
            btcChainInstanceId: "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39",
            btcb2AmountSats: 50_000_000,
            btcAmountSats: 5_000,
            btcb2FeeCapSats: 3_000,
            btcFeeCapSats: 3_000,
            btcb2DeadlineLabel: "250 blocks (unix 1765710000)",
            btcDeadlineLabel: "180 blocks (unix 1765706400)",
            intentSHA256: "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652",
            expiresAtMs: 1_765_700_060_000
        )
    }
}
