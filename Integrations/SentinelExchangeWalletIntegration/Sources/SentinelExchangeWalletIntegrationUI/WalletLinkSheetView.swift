import SwiftUI
import NodePocketCore
import SentinelExchangeWalletIntegration

/// Minimal isolated Exchange Wallet-Link (`sentinel-wallet-link/v1`) review & approval sheet.
/// Displays pairing code, trusted origin, account ref, chain/network/instance anchor, selected address,
/// explicit local operator approval (never automatic), status badges, and unilateral revocation.
/// Keeps standalone wallet fully functional when Exchange is unavailable or unconfigured.
public struct WalletLinkSheetView: View {
    public let ownerUsername: String
    public let walletName: String
    public let selectedAddress: String
    public let trustedOrigin: String
    public let checkpointHeight: Int
    public let chainInstanceId: String
    public let isOperatorAuthenticated: Bool
    public let displayedChallenge: WalletLinkChallenge?
    public let userConfirmedNonSpending: Binding<Bool>?

    @State public var activeRecord: WalletLinkPairingRecord?
    @State public var statusMessage: String?
    @State public var errorMessage: String?
    @State public var isBusy: Bool = false

    public var onStartPairing: (() async throws -> WalletLinkPairingRecord)?
    public var onRefreshStatus: ((WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord)?
    public var onConfirmDisplayedChallenge: (() async throws -> Void)?
    public var onCancelDisplayedChallenge: (() -> Void)?
    public var onApproveAndProve: ((WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord)?
    public var onRevokePairing: ((WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord)?

    @Environment(\.dismiss) private var dismiss

    public init(
        ownerUsername: String,
        walletName: String,
        selectedAddress: String,
        trustedOrigin: String,
        checkpointHeight: Int,
        chainInstanceId: String,
        isOperatorAuthenticated: Bool,
        initialRecord: WalletLinkPairingRecord? = nil,
        displayedChallenge: WalletLinkChallenge? = nil,
        userConfirmedNonSpending: Binding<Bool>? = nil,
        onStartPairing: (() async throws -> WalletLinkPairingRecord)? = nil,
        onRefreshStatus: ((WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord)? = nil,
        onConfirmDisplayedChallenge: (() async throws -> Void)? = nil,
        onCancelDisplayedChallenge: (() -> Void)? = nil,
        onApproveAndProve: ((WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord)? = nil,
        onRevokePairing: ((WalletLinkPairingRecord) async throws -> WalletLinkPairingRecord)? = nil
    ) {
        self.ownerUsername = ownerUsername
        self.walletName = walletName
        self.selectedAddress = selectedAddress
        self.trustedOrigin = trustedOrigin
        self.checkpointHeight = checkpointHeight
        self.chainInstanceId = chainInstanceId
        self.isOperatorAuthenticated = isOperatorAuthenticated
        self.displayedChallenge = displayedChallenge
        self.userConfirmedNonSpending = userConfirmedNonSpending
        _activeRecord = State(initialValue: initialRecord)
        self.onStartPairing = onStartPairing
        self.onRefreshStatus = onRefreshStatus
        self.onConfirmDisplayedChallenge = onConfirmDisplayedChallenge
        self.onCancelDisplayedChallenge = onCancelDisplayedChallenge
        self.onApproveAndProve = onApproveAndProve
        self.onRevokePairing = onRevokePairing
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Exchange Wallet Link (Regtest Prototype)")
                        .font(.title3)
                        .bold()
                    Text("Protocol: \(WalletLinkConstants.protocolId) • Scope: ownership_proof (non-spending)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Close") {
                    onCancelDisplayedChallenge?()
                    dismiss()
                }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            GroupBox(label: Label("Verified Pairing Context", systemImage: "lock.shield")) {
                VStack(alignment: .leading, spacing: 6) {
                    infoRow("Trusted Origin", trustedOrigin)
                    infoRow("Operator / Wallet", "\(ownerUsername) / \(walletName)")
                    infoRow("Chain / Network", "\(WalletLinkConstants.supportedChainId) / \(WalletLinkConstants.supportedNetwork)")
                    infoRow("Checkpoint Height", "\(checkpointHeight)")
                    infoRow("Test Ledger Anchor", chainInstanceId)
                    infoRow("Wallet Address", selectedAddress)
                    if let acct = activeRecord?.accountRef, !acct.isEmpty {
                        infoRow("Exchange Account", acct)
                    }
                }
                .font(.caption)
                .padding(6)
            }

            if let rec = activeRecord {
                GroupBox(label: Label("Pairing Status", systemImage: "link")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Verification Code:")
                                .foregroundColor(.secondary)
                            Text(rec.verificationCode)
                                .font(.system(.title3, design: .monospaced))
                                .bold()
                            Spacer()
                            statusBadge(for: rec.state)
                        }

                        HStack {
                            Text("Proof Profile Gate:")
                                .foregroundColor(.secondary)
                            let effectiveStatus: WalletLinkVerificationStatus = (rec.state == .revoked || rec.state == .expired || rec.state == .denied)
                                ? .unverifiedNoTrading
                                : rec.verificationStatus
                            Text(effectiveStatus.rawValue)
                                .font(.caption)
                                .bold()
                                .foregroundColor(effectiveStatus == .verified ? .green : .orange)
                        }

                        if rec.verificationStatus == .unverifiedNoTrading {
                            Text("Ownership proof profile is pending ratification. Pairing stays UNVERIFIED/NO_TRADING and grants zero spending authority.")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(6)
                }
            }

            if let ch = displayedChallenge {
                GroupBox(label: Label("Displayed Ownership Challenge (Explicit Confirmation Required)", systemImage: "checkmark.shield")) {
                    VStack(alignment: .leading, spacing: 5) {
                        infoRow("Origin", ch.origin)
                        infoRow("Account Ref", ch.accountRef)
                        infoRow("Wallet Address", ch.walletAddress)
                        infoRow("Chain / Network", "\(ch.chainId) / \(ch.network)")
                        infoRow("Ledger Anchor", ch.chainInstanceId)
                        infoRow("Request ID", ch.requestId)
                        infoRow("Expires At (ms)", "\(ch.expiresAtMs)")
                        infoRow("Purpose", "NON-SPENDING OWNERSHIP PROOF ONLY (no funds moved, no tx signed)")
                        if let binding = userConfirmedNonSpending {
                            Toggle("I have verified the displayed fields above and explicitly confirm this NON-SPENDING ownership proof.", isOn: binding)
                                .font(.caption)
                                .padding(.top, 4)
                        }
                    }
                    .font(.caption)
                    .padding(6)
                }
            }

            if !isOperatorAuthenticated {
                Text("Unlock local Wallet Manager authentication before approving or proving wallet ownership.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(.blue)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if activeRecord == nil || activeRecord?.state == .expired || activeRecord?.state == .denied || activeRecord?.state == .revoked {
                    Button("Start Pairing") {
                        Task { await performStart() }
                    }
                    .disabled(isBusy || !isOperatorAuthenticated || onStartPairing == nil)
                    .buttonStyle(.borderedProminent)
                } else if let rec = activeRecord {
                    Button("Check Status") {
                        Task { await performRefresh(rec) }
                    }
                    .disabled(isBusy || onRefreshStatus == nil)
                    .buttonStyle(.bordered)

                    if rec.state == .browserApproved || rec.state == .proofPending {
                        let requiresExplicitConfirm = (userConfirmedNonSpending != nil)
                        let hasExplicitConfirm = (displayedChallenge != nil) && (userConfirmedNonSpending?.wrappedValue ?? true)
                        Button("Approve & Sign Ownership Proof") {
                            Task { await performApproveAndProve(rec) }
                        }
                        .disabled(isBusy || !isOperatorAuthenticated || onApproveAndProve == nil || (requiresExplicitConfirm && !hasExplicitConfirm))
                        .buttonStyle(.borderedProminent)

                        if displayedChallenge != nil, let onCancelDisplayedChallenge {
                            Button("Cancel Challenge") {
                                onCancelDisplayedChallenge()
                                statusMessage = "Displayed ownership challenge canceled."
                            }
                            .disabled(isBusy)
                            .buttonStyle(.bordered)
                        }
                    }

                    Spacer()

                    Button("Revoke Pairing", role: .destructive) {
                        Task { await performRevoke(rec) }
                    }
                    .disabled(isBusy || onRevokePairing == nil)
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 520, idealWidth: 560)
        .onDisappear {
            onCancelDisplayedChallenge?()
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text("\(label):")
                .foregroundColor(.secondary)
                .frame(width: 120, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private func statusBadge(for state: WalletLinkState) -> some View {
        let color: Color
        switch state {
        case .verified: color = .green
        case .pending, .browserApproved, .proofPending: color = .blue
        case .expired, .denied, .revoked: color = .orange
        }
        return Text(state.rawValue.uppercased())
            .font(.caption2)
            .bold()
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundColor(color)
    }

    @MainActor
    private func performStart() async {
        guard let onStartPairing else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }
        do {
            let rec = try await onStartPairing()
            activeRecord = rec
            statusMessage = "Enter verification code \(rec.verificationCode) in your authenticated Exchange browser session."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func performRefresh(_ rec: WalletLinkPairingRecord) async {
        guard let onRefreshStatus else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            activeRecord = try await onRefreshStatus(rec)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func performApproveAndProve(_ rec: WalletLinkPairingRecord) async {
        guard let onApproveAndProve else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            if let onConfirmDisplayedChallenge {
                try await onConfirmDisplayedChallenge()
            }
            activeRecord = try await onApproveAndProve(rec)
            statusMessage = "Non-spending ownership proof submitted cleanly."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func performRevoke(_ rec: WalletLinkPairingRecord) async {
        guard let onRevokePairing else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            activeRecord = try await onRevokePairing(rec)
            statusMessage = "Pairing revoked unilaterally. Standalone wallet assets and recovery remain untouched."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
