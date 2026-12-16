import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration

/// Strictly read-only, non-authoritative synthetic regtest trade-intent preview sheet (`INT-03W`).
/// - Permanently displays `REGTEST FIXTURE ONLY` and `NOT A TRADE — NOT AUTHORIZED TO SPEND`.
/// - Explicitly labels the BTC leg as requiring an independent supported BTC wallet with BTC verification unavailable.
/// - Contains ZERO signing buttons, ZERO transaction creation/broadcast controls, and ZERO spend/custody authority.
public struct TradePreviewSheetView: View {
    public let validatedPreview: ValidatedTradePreview
    public var preview: TradePreviewDisplayModel { validatedPreview.displayModel }
    public let fixtureClockNotice: String?
    @Environment(\.dismiss) private var dismiss

    /// Strictly sealed to `ValidatedTradePreview` (unforgeable — cannot be constructed from raw/hardcoded fields).
    public init(validatedPreview: ValidatedTradePreview, fixtureClockNotice: String? = nil) {
        self.validatedPreview = validatedPreview
        self.fixtureClockNotice = fixtureClockNotice
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let fixtureClockNotice {
                Text(fixtureClockNotice)
                    .font(.caption2)
                    .bold()
                    .foregroundColor(.red)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Synthetic Trade Intent Preview (Read-Only)")
                        .font(.title3)
                        .bold()
                    Text("\(preview.modeBanner) • \(preview.nonAuthoritativeNotice)")
                        .font(.caption)
                        .bold()
                        .foregroundColor(.orange)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text("REGTEST FIXTURE ONLY — NOT A TRADE / NOT AUTHORIZED TO SPEND. No order entry, balance reservation, signing, HTLC execution, or broadcast is permitted from this view.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))

            GroupBox(label: Label("Verified Context & Binding", systemImage: "lock.shield")) {
                VStack(alignment: .leading, spacing: 5) {
                    row("Origin", preview.origin)
                    row("Participant Role", preview.participantRole.rawValue.uppercased())
                    row("Pairing / Request", "\(preview.pairingId) / \(preview.requestId)")
                    row("Account Ref", preview.accountRef)
                    row("Intent SHA-256", preview.intentSHA256)
                }
                .font(.caption)
                .padding(6)
            }

            HStack(alignment: .top, spacing: 12) {
                GroupBox(label: Label("BTCB2 Leg (Local Node Scope)", systemImage: "bitcoinsign.circle")) {
                    VStack(alignment: .leading, spacing: 5) {
                        row("Amount (sats)", "\(preview.btcb2AmountSats)")
                        row("Fee Cap (sats)", "\(preview.btcb2FeeCapSats)")
                        row("Deadline", preview.btcb2DeadlineLabel)
                        row("BTCB2 Anchor", preview.btcb2ChainInstanceId)
                    }
                    .font(.caption)
                    .padding(6)
                }

                GroupBox(label: Label("BTC Leg (External Wallet Required)", systemImage: "exclamationmark.shield")) {
                    VStack(alignment: .leading, spacing: 5) {
                        row("Amount (sats)", "\(preview.btcAmountSats)")
                        row("Fee Cap (sats)", "\(preview.btcFeeCapSats)")
                        row("Deadline", preview.btcDeadlineLabel)
                        row("BTC Anchor", preview.btcChainInstanceId)
                        Text("Requires independent supported BTC wallet. BTC chain verification is unavailable on this BTCB2 node.")
                            .font(.caption2)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                    .font(.caption)
                    .padding(6)
                }
            }

            HStack {
                Text("Read-only preview • Zero signing or broadcast capability")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Close Preview") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(minWidth: 640, idealWidth: 700)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text("\(label):")
                .foregroundColor(.secondary)
                .frame(width: 112, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        }
    }
}
