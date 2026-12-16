import Foundation
import Darwin

/// Scoped, non-secret pairing record persisted per operator and wallet.
/// Never stores device credentials, wallet passphrases, or private keys.
public struct WalletLinkPairingRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { pairingId }
    public let pairingId: String
    public let ownerUsername: String
    public let walletName: String
    public let exchangeOrigin: String
    public var accountRef: String?
    public let chainId: String
    public let network: String
    public let chainInstanceId: String
    public let address: String
    public let verificationCode: String
    public var state: WalletLinkState
    public var verificationStatus: WalletLinkVerificationStatus
    public let expiresAtMs: Int64
    public let createdAtMs: Int64
    public var updatedAtMs: Int64
    public var revokedAtMs: Int64?
    public var lastRequestId: String?
    public var lastProofSigScheme: String?
    public var lastProofBase64: String?

    public init(
        pairingId: String,
        ownerUsername: String,
        walletName: String,
        exchangeOrigin: String,
        accountRef: String? = nil,
        chainId: String = WalletLinkConstants.supportedChainId,
        network: String = WalletLinkConstants.supportedNetwork,
        chainInstanceId: String,
        address: String,
        verificationCode: String,
        state: WalletLinkState = .pending,
        verificationStatus: WalletLinkVerificationStatus = .unverifiedNoTrading,
        expiresAtMs: Int64,
        createdAtMs: Int64,
        updatedAtMs: Int64? = nil,
        revokedAtMs: Int64? = nil,
        lastRequestId: String? = nil,
        lastProofSigScheme: String? = nil,
        lastProofBase64: String? = nil
    ) {
        self.pairingId = pairingId
        self.ownerUsername = ownerUsername.lowercased()
        self.walletName = walletName
        self.exchangeOrigin = exchangeOrigin
        self.accountRef = accountRef
        self.chainId = chainId
        self.network = network
        self.chainInstanceId = chainInstanceId
        self.address = address
        self.verificationCode = verificationCode
        self.state = state
        self.verificationStatus = verificationStatus
        self.expiresAtMs = expiresAtMs
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs ?? createdAtMs
        self.revokedAtMs = revokedAtMs
        self.lastRequestId = lastRequestId
        self.lastProofSigScheme = lastProofSigScheme
        self.lastProofBase64 = lastProofBase64
    }
}

/// Protected local storage interface for high-entropy short-lived device credentials.
public protocol WalletLinkCredentialVault: Sendable {
    func saveCredential(_ credential: String, forPairingId pairingId: String) throws
    func loadCredential(forPairingId pairingId: String) throws -> String?
    func deleteCredential(forPairingId pairingId: String) throws
}

/// Owner-only (`0600`) isolated file-backed credential vault for headless/regtest/disposable environments.
public final class FileProtectedWalletLinkCredentialVault: WalletLinkCredentialVault, @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func saveCredential(_ credential: String, forPairingId pairingId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var map = try loadAllLocked()
        map[pairingId] = credential
        try persistLocked(map)
    }

    public func loadCredential(forPairingId pairingId: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return try loadAllLocked()[pairingId]
    }

    public func deleteCredential(forPairingId pairingId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var map = try loadAllLocked()
        map.removeValue(forKey: pairingId)
        try persistLocked(map)
    }

    private func loadAllLocked() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [:] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    private func persistLocked(_ map: [String: String]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(map)
        try data.write(to: fileURL, options: .atomic)
        chmod(fileURL.path, 0o600)
    }
}

/// Owner-only (`0600`) scoped pairing registry per operator and wallet.
/// Unilateral revocation preserves immutable prior bindings/evidence and never alters wallet assets.
public final class WalletLinkPairingStore: @unchecked Sendable {
    private struct PersistedStore: Codable {
        var schemaVersion: Int = 1
        var records: [WalletLinkPairingRecord] = []
        var consumedChallengeKeys: Set<String> = []
    }

    private let lock = NSLock()
    private let fileURL: URL
    public let credentialVault: any WalletLinkCredentialVault
    private var state: PersistedStore

    public init(storageDirectory: URL, credentialVault: (any WalletLinkCredentialVault)? = nil) throws {
        try FileManager.default.createDirectory(
            at: storageDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        self.fileURL = storageDirectory.appendingPathComponent("wallet_link_pairings.json")
        self.credentialVault = credentialVault ?? FileProtectedWalletLinkCredentialVault(
            fileURL: storageDirectory.appendingPathComponent("wallet_link_credentials.vault")
        )
        if FileManager.default.fileExists(atPath: self.fileURL.path) {
            let data = try Data(contentsOf: self.fileURL)
            self.state = try JSONDecoder().decode(PersistedStore.self, from: data)
        } else {
            self.state = PersistedStore()
        }
    }

    /// Inserts a new pairing record OR accepts an exact idempotent duplicate ONLY (`INT-04XW` W2).
    /// Refuses to overwrite any existing terminal (`.revoked`/`.expired`/`.denied`) or differing record/credential.
    public func saveRecord(_ record: WalletLinkPairingRecord, deviceCredential: String? = nil) throws {
        lock.lock()
        defer { lock.unlock() }
        if let existing = state.records.first(where: { $0.pairingId == record.pairingId }) {
            // Never overwrite a terminal record or mutate an existing immutable pairing record via saveRecord
            guard existing == record else {
                throw WalletLinkError.staleAuthorityRejected(
                    "Refusing to overwrite existing pairing record '\(record.pairingId)' (current state: '\(existing.state.rawValue)')."
                )
            }
            if let cred = deviceCredential, !cred.isEmpty {
                let existingCred = try credentialVault.loadCredential(forPairingId: record.pairingId)
                if let existingCred, existingCred != cred {
                    throw WalletLinkError.staleAuthorityRejected(
                        "Refusing to overwrite existing protected device_credential for pairing '\(record.pairingId)'."
                    )
                }
            }
            return
        }
        state.records.append(record)
        try persistLocked()
        if let cred = deviceCredential, !cred.isEmpty {
            try credentialVault.saveCredential(cred, forPairingId: record.pairingId)
        }
    }

    public func records(forOwner ownerUsername: String, walletName: String) -> [WalletLinkPairingRecord] {
        lock.lock()
        defer { lock.unlock() }
        let owner = ownerUsername.lowercased()
        return state.records.filter { $0.ownerUsername == owner && $0.walletName == walletName }
    }

    public func record(pairingId: String, ownerUsername: String, walletName: String) throws -> WalletLinkPairingRecord {
        lock.lock()
        defer { lock.unlock() }
        guard let rec = state.records.first(where: { $0.pairingId == pairingId }) else {
            throw WalletLinkError.pairingNotFound(pairingId)
        }
        guard rec.ownerUsername == ownerUsername.lowercased() && rec.walletName == walletName else {
            throw WalletLinkError.walletMismatch("Pairing '\(pairingId)' does not belong to operator '\(ownerUsername)' / wallet '\(walletName)'.")
        }
        return rec
    }

    /// Owner- and wallet-scoped protected credential lookup (never exposes another operator's credential).
    public func deviceCredential(forPairingId pairingId: String, ownerUsername: String, walletName: String) throws -> String? {
        _ = try record(pairingId: pairingId, ownerUsername: ownerUsername, walletName: walletName)
        return try credentialVault.loadCredential(forPairingId: pairingId)
    }

    /// Applies an authenticated Exchange status update with strict terminal-state monotonicity:
    /// refuses delayed status resurrection once a local record is `.revoked`, `.expired`, or `.denied`.
    @discardableResult
    public func applyAuthenticatedStatusUpdate(
        pairingId: String,
        ownerUsername: String,
        walletName: String,
        newState: WalletLinkState,
        verificationStatus: WalletLinkVerificationStatus,
        accountRef: String?,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws -> WalletLinkPairingRecord {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = state.records.firstIndex(where: { $0.pairingId == pairingId }) else {
            throw WalletLinkError.pairingNotFound(pairingId)
        }
        let existing = state.records[idx]
        guard existing.ownerUsername == ownerUsername.lowercased() && existing.walletName == walletName else {
            throw WalletLinkError.walletMismatch("Pairing '\(pairingId)' does not belong to operator '\(ownerUsername)' / wallet '\(walletName)'.")
        }
        // Reject delayed status resurrection of terminal local states
        if existing.state == .revoked || existing.state == .expired || existing.state == .denied {
            if newState != existing.state {
                throw WalletLinkError.staleAuthorityRejected(
                    "Refusing delayed status resurrection from terminal local state '\(existing.state.rawValue)' to '\(newState.rawValue)'."
                )
            }
            return existing
        }
        if let existingAccount = existing.accountRef, let incomingAccount = accountRef,
           !existingAccount.isEmpty, existingAccount != incomingAccount {
            throw WalletLinkError.accountMismatch(expected: existingAccount, actual: incomingAccount)
        }
        var updated = existing
        updated.state = newState
        updated.verificationStatus = verificationStatus
        if updated.accountRef == nil, let incomingAccount = accountRef, !incomingAccount.isEmpty {
            updated.accountRef = incomingAccount
        }
        updated.updatedAtMs = nowMs
        state.records[idx] = updated
        try persistLocked()
        return updated
    }

    /// Checks and records challenge replay consumption atomically.
    /// Returns `true` if fresh and newly consumed; `false` if already consumed.
    public func consumeChallengeIfFresh(pairingId: String, requestId: String, nonce: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(pairingId)|\(requestId)|\(nonce)"
        guard !state.consumedChallengeKeys.contains(key) else {
            return false
        }
        state.consumedChallengeKeys.insert(key)
        try persistLocked()
        return true
    }

    /// Atomically verifies current record eligibility (`.browserApproved`/`.proofPending`, non-expired,
    /// matching immutable owner/wallet/origin/address/chainInstance) AND reserves the replay key under one lock.
    public func reserveEligibleChallengeAtomically(
        pairingId: String,
        ownerUsername: String,
        walletName: String,
        expectedOrigin: String,
        expectedAddress: String,
        expectedChainInstanceId: String,
        requestId: String,
        nonce: String,
        nowMs: Int64
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let rec = state.records.first(where: { $0.pairingId == pairingId }) else {
            throw WalletLinkError.pairingNotFound(pairingId)
        }
        guard rec.ownerUsername == ownerUsername.lowercased() && rec.walletName == walletName else {
            throw WalletLinkError.walletMismatch("Pairing '\(pairingId)' does not belong to operator '\(ownerUsername)' / wallet '\(walletName)'.")
        }
        guard rec.exchangeOrigin == expectedOrigin else {
            throw WalletLinkError.untrustedOrigin(expectedOrigin)
        }
        guard rec.address == expectedAddress else {
            throw WalletLinkError.addressMismatch(expected: rec.address, actual: expectedAddress)
        }
        guard rec.chainInstanceId == expectedChainInstanceId else {
            throw WalletLinkError.chainInstanceMismatch(expected: rec.chainInstanceId, actual: expectedChainInstanceId)
        }
        guard nowMs < rec.expiresAtMs else {
            throw WalletLinkError.challengeExpired
        }
        switch rec.state {
        case .browserApproved, .proofPending:
            break
        case .revoked:
            throw WalletLinkError.pairingRevoked(pairingId)
        case .expired:
            throw WalletLinkError.challengeExpired
        case .denied, .pending, .verified:
            throw WalletLinkError.staleAuthorityRejected("Pairing '\(pairingId)' state '\(rec.state.rawValue)' is ineligible for proof signing.")
        }
        let key = "\(pairingId)|\(requestId)|\(nonce)"
        guard !state.consumedChallengeKeys.contains(key) else {
            throw WalletLinkError.replayedRequest(requestId)
        }
        state.consumedChallengeKeys.insert(key)
        try persistLocked()
    }

    /// Unilaterally revokes a pairing locally, deleting the device credential while preserving
    /// the immutable pairing/address binding record for audit and independent recovery.
    @discardableResult
    public func revokeLocally(
        pairingId: String,
        ownerUsername: String,
        walletName: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws -> WalletLinkPairingRecord {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = state.records.firstIndex(where: { $0.pairingId == pairingId }) else {
            throw WalletLinkError.pairingNotFound(pairingId)
        }
        let existing = state.records[idx]
        guard existing.ownerUsername == ownerUsername.lowercased() && existing.walletName == walletName else {
            throw WalletLinkError.walletMismatch("Cannot revoke pairing owned by another operator/wallet.")
        }
        var updated = existing
        updated.state = .revoked
        updated.verificationStatus = .unverifiedNoTrading
        updated.revokedAtMs = nowMs
        updated.updatedAtMs = nowMs
        state.records[idx] = updated
        try persistLocked()
        try? credentialVault.deleteCredential(forPairingId: pairingId)
        return updated
    }

    private func persistLocked() throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: .atomic)
            chmod(fileURL.path, 0o600)
        } catch {
            throw WalletLinkError.storageError(error.localizedDescription)
        }
    }
}
