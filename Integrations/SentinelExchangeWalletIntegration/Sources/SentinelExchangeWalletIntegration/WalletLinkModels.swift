import Foundation

public enum WalletLinkConstants {
    public static let protocolId = "sentinel-wallet-link/v1"
    public static let operationAddressProve = "address.prove"
    public static let purposeOwnershipProof = "OWNERSHIP_PROOF_NOT_SPEND"
    public static let scopeOwnershipProof = "ownership_proof"
    public static let domainPrefix = "sentinel-wallet-link/v1:address.prove\n"
    public static let sigSchemeBIP322SimpleP2WPKH = "bip322-simple-p2wpkh-v0"
    public static let supportedChainId = "BTCB2"
    public static let supportedNetwork = "regtest"
    public static let canonicalRegtestGenesisHash = "0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"
    public static let maxPendingTTLMs: Int64 = 300_000
    public static let maxSafeIntegerMs: Int64 = 9_007_199_254_740_991
    public static let activationURLScheme = "sentinelwallet"
    public static let activationURLHost = "wallet-link"

    /// Validates that `chain_instance_id` is an exact 64-character lowercase hex block hash
    /// at a positive checkpoint height (rejects shared regtest genesis hash and fallback labels like `btcb2-regtest-local`).
    public static func isValidChainInstanceId(_ value: String) -> Bool {
        guard value.utf8.count == 64 else { return false }
        guard value != canonicalRegtestGenesisHash else { return false }
        return value.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
        }
    }
}

/// Pinned non-genesis fixture checkpoint anchor (`height > 0` + 64 lowercase hex block hash)
/// derived from the isolated BTCB2 regtest ledger manifest (`INT-02R`).
public struct WalletLinkChainCheckpoint: Codable, Sendable, Equatable {
    public let chainId: String
    public let network: String
    public let checkpointHeight: Int
    public let chainInstanceId: String

    enum CodingKeys: String, CodingKey {
        case chainId = "chain_id"
        case network = "network"
        case checkpointHeight = "checkpoint_height"
        case chainInstanceId = "chain_instance_id"
    }

    public init(
        chainId: String = WalletLinkConstants.supportedChainId,
        network: String = WalletLinkConstants.supportedNetwork,
        checkpointHeight: Int,
        chainInstanceId: String
    ) throws {
        guard chainId == WalletLinkConstants.supportedChainId else {
            throw WalletLinkError.chainMismatch(expected: WalletLinkConstants.supportedChainId, actual: chainId)
        }
        guard network == WalletLinkConstants.supportedNetwork else {
            throw WalletLinkError.networkMismatch(expected: WalletLinkConstants.supportedNetwork, actual: network)
        }
        guard checkpointHeight > 0 else {
            throw WalletLinkError.invalidChallengeField("checkpoint_height must be > 0 (genesis-only anchor is insufficient)")
        }
        guard WalletLinkConstants.isValidChainInstanceId(chainInstanceId) else {
            throw WalletLinkError.chainInstanceMismatch(
                expected: "64-lowercase-hex block hash at height > 0",
                actual: chainInstanceId
            )
        }
        self.chainId = chainId
        self.network = network
        self.checkpointHeight = checkpointHeight
        self.chainInstanceId = chainInstanceId
    }
}

public enum WalletLinkState: String, Codable, Sendable, Equatable {
    case pending = "pending"
    case browserApproved = "browser_approved"
    case proofPending = "proof_pending"
    case verified = "verified"
    case expired = "expired"
    case revoked = "revoked"
    case denied = "denied"
}

public enum WalletLinkVerificationStatus: String, Codable, Sendable, Equatable {
    case unverifiedNoTrading = "UNVERIFIED/NO_TRADING"
    case verified = "VERIFIED"
}

public enum WalletLinkError: Error, LocalizedError, Sendable, Equatable {
    case untrustedOrigin(String)
    case insecureTransport(String)
    case redirectRejected(String)
    case malformedSchema(String)
    case duplicateJSONKey(String)
    case unknownJSONKey(String)
    case nonASCIIIdentifier(String)
    case chainMismatch(expected: String, actual: String)
    case networkMismatch(expected: String, actual: String)
    case chainInstanceMismatch(expected: String, actual: String)
    case walletMismatch(String)
    case addressMismatch(expected: String, actual: String)
    case accountMismatch(expected: String, actual: String)
    case challengeExpired
    case pendingTTLExceeded(Int64)
    case replayedRequest(String)
    case invalidChallengeField(String)
    case proofUnsupported(String)
    case proofVerificationFailed(String)
    case signingMessageMismatch
    case staleAuthorityRejected(String)
    case unauthenticated(String)
    case pairingNotFound(String)
    case pairingRevoked(String)
    case networkUnavailable(String)
    case httpError(statusCode: Int, message: String)
    case storageError(String)
    case activationURLRejected(String)
    case walletRelockFailed(String)

    public var errorDescription: String? {
        switch self {
        case .untrustedOrigin(let origin): return "Untrusted Exchange origin rejected: \(origin)"
        case .insecureTransport(let msg): return "Insecure transport rejected: \(msg)"
        case .redirectRejected(let loc): return "HTTP redirect rejected fail-closed: \(loc)"
        case .malformedSchema(let msg): return "Malformed wallet-link schema: \(msg)"
        case .duplicateJSONKey(let key): return "Duplicate JSON key rejected: \(key)"
        case .unknownJSONKey(let key): return "Unknown JSON key rejected: \(key)"
        case .nonASCIIIdentifier(let field): return "Non-ASCII identifier rejected in field: \(field)"
        case .chainMismatch(let exp, let act): return "Chain mismatch: expected \(exp), got \(act)"
        case .networkMismatch(let exp, let act): return "Network mismatch: expected \(exp), got \(act)"
        case .chainInstanceMismatch(let exp, let act): return "Chain instance anchor mismatch: expected \(exp), got \(act)"
        case .walletMismatch(let msg): return "Wallet ownership mismatch: \(msg)"
        case .addressMismatch(let exp, let act): return "Address mismatch: expected \(exp), got \(act)"
        case .accountMismatch(let exp, let act): return "Account reference mismatch: expected \(exp), got \(act)"
        case .challengeExpired: return "Ownership proof challenge has expired."
        case .pendingTTLExceeded(let ms): return "Pending pairing TTL (\(ms)ms) exceeds maximum allowed 300000ms."
        case .replayedRequest(let id): return "Replayed wallet-link request rejected: \(id)"
        case .invalidChallengeField(let msg): return "Invalid challenge field: \(msg)"
        case .proofUnsupported(let msg): return "Ownership proof profile unsupported: \(msg)"
        case .proofVerificationFailed(let msg): return "Ownership proof self-verification failed: \(msg)"
        case .signingMessageMismatch: return "Server-supplied signing_message did not match locally reconstructed canonical message."
        case .staleAuthorityRejected(let msg): return "Stale or inconsistent server authority rejected fail-closed: \(msg)"
        case .unauthenticated(let msg): return "Local operator authentication required: \(msg)"
        case .pairingNotFound(let id): return "Pairing record not found: \(id)"
        case .pairingRevoked(let id): return "Pairing has been revoked: \(id)"
        case .networkUnavailable(let msg): return "Exchange endpoint unavailable (standalone wallet unaffected): \(msg)"
        case .httpError(let code, let msg): return "Exchange returned HTTP \(code): \(msg)"
        case .storageError(let msg): return "Protected wallet-link storage error: \(msg)"
        case .activationURLRejected(let msg): return "Activation URL rejected: \(msg)"
        case .walletRelockFailed(let msg): return "Wallet relock failed after ownership proof signing (failing closed): \(msg)"
        }
    }
}

/// Exact typed 14-key ownership-proof challenge per `INT-02R` (`sentinel-wallet-link/v1`).
/// Canonical sorted keys:
/// `account_ref`, `chain_id`, `chain_instance_id`, `expires_at_ms`, `network`, `nonce`,
/// `operation`, `origin`, `pairing_id`, `protocol`, `purpose`, `request_id`, `scope`, `wallet_address`.
public struct WalletLinkChallenge: Codable, Sendable, Equatable {
    public let protocolId: String
    public let operation: String
    public let pairingId: String
    public let requestId: String
    public let origin: String
    public let accountRef: String
    public let chainId: String
    public let network: String
    public let chainInstanceId: String
    public let walletAddress: String
    public let purpose: String
    public let nonce: String
    public let expiresAtMs: Int64
    public let scope: String

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case protocolId = "protocol"
        case operation = "operation"
        case pairingId = "pairing_id"
        case requestId = "request_id"
        case origin = "origin"
        case accountRef = "account_ref"
        case chainId = "chain_id"
        case network = "network"
        case chainInstanceId = "chain_instance_id"
        case walletAddress = "wallet_address"
        case purpose = "purpose"
        case nonce = "nonce"
        case expiresAtMs = "expires_at_ms"
        case scope = "scope"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        operation: String = WalletLinkConstants.operationAddressProve,
        pairingId: String,
        requestId: String,
        origin: String,
        accountRef: String,
        chainId: String = WalletLinkConstants.supportedChainId,
        network: String = WalletLinkConstants.supportedNetwork,
        chainInstanceId: String,
        walletAddress: String,
        purpose: String = WalletLinkConstants.purposeOwnershipProof,
        nonce: String,
        expiresAtMs: Int64,
        scope: String = WalletLinkConstants.scopeOwnershipProof
    ) {
        self.protocolId = protocolId
        self.operation = operation
        self.pairingId = pairingId
        self.requestId = requestId
        self.origin = origin
        self.accountRef = accountRef
        self.chainId = chainId
        self.network = network
        self.chainInstanceId = chainInstanceId
        self.walletAddress = walletAddress
        self.purpose = purpose
        self.nonce = nonce
        self.expiresAtMs = expiresAtMs
        self.scope = scope
    }

    /// Validates fixed contract fields, ASCII identifiers, 64-hex chain_instance_id,
    /// safe integer ms expiry, and context bindings.
    public func validate(
        expectedOrigin: String,
        expectedPairingId: String,
        expectedAddress: String,
        expectedChainId: String = WalletLinkConstants.supportedChainId,
        expectedNetwork: String = WalletLinkConstants.supportedNetwork,
        expectedChainInstanceId: String,
        expectedAccountRef: String? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws {
        guard protocolId == WalletLinkConstants.protocolId else {
            throw WalletLinkError.invalidChallengeField("protocol must equal \(WalletLinkConstants.protocolId)")
        }
        guard operation == WalletLinkConstants.operationAddressProve else {
            throw WalletLinkError.invalidChallengeField("operation must equal \(WalletLinkConstants.operationAddressProve)")
        }
        guard purpose == WalletLinkConstants.purposeOwnershipProof else {
            throw WalletLinkError.invalidChallengeField("purpose must equal \(WalletLinkConstants.purposeOwnershipProof)")
        }
        guard scope == WalletLinkConstants.scopeOwnershipProof else {
            throw WalletLinkError.invalidChallengeField("scope must equal \(WalletLinkConstants.scopeOwnershipProof)")
        }

        let asciiFields: [(String, String)] = [
            ("protocol", protocolId),
            ("operation", operation),
            ("pairing_id", pairingId),
            ("request_id", requestId),
            ("origin", origin),
            ("account_ref", accountRef),
            ("chain_id", chainId),
            ("network", network),
            ("chain_instance_id", chainInstanceId),
            ("wallet_address", walletAddress),
            ("purpose", purpose),
            ("nonce", nonce),
            ("scope", scope)
        ]
        for (name, val) in asciiFields {
            guard !val.isEmpty else {
                throw WalletLinkError.invalidChallengeField("\(name) must be non-empty")
            }
            guard val.utf8.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else {
                throw WalletLinkError.nonASCIIIdentifier(name)
            }
        }

        guard WalletLinkConstants.isValidChainInstanceId(chainInstanceId) else {
            throw WalletLinkError.chainInstanceMismatch(
                expected: "64-lowercase-hex checkpoint block hash",
                actual: chainInstanceId
            )
        }
        guard expiresAtMs > 0 && expiresAtMs <= WalletLinkConstants.maxSafeIntegerMs else {
            throw WalletLinkError.invalidChallengeField("expires_at_ms out of safe integer ms range")
        }
        guard expiresAtMs > nowMs else {
            throw WalletLinkError.challengeExpired
        }
        guard pairingId == expectedPairingId else {
            throw WalletLinkError.invalidChallengeField("pairing_id mismatch")
        }
        guard origin == expectedOrigin else {
            throw WalletLinkError.untrustedOrigin(origin)
        }
        guard chainId == expectedChainId else {
            throw WalletLinkError.chainMismatch(expected: expectedChainId, actual: chainId)
        }
        guard network == expectedNetwork else {
            throw WalletLinkError.networkMismatch(expected: expectedNetwork, actual: network)
        }
        guard chainInstanceId == expectedChainInstanceId else {
            throw WalletLinkError.chainInstanceMismatch(expected: expectedChainInstanceId, actual: chainInstanceId)
        }
        guard walletAddress == expectedAddress else {
            throw WalletLinkError.addressMismatch(expected: expectedAddress, actual: walletAddress)
        }
        if let expectedAcct = expectedAccountRef, !expectedAcct.isEmpty, accountRef != expectedAcct {
            throw WalletLinkError.accountMismatch(expected: expectedAcct, actual: accountRef)
        }
    }
}

// MARK: - Wire Payloads (/api/v1/wallet-link/{start,status,proof,revoke})
// Canonical INT-02J wire conformance:
// - Every request includes `protocol: "sentinel-wallet-link/v1"`.
// - Every response uses `status` (never `state`).
// - `start` request uses `wallet_address`; `proof` request keeps exact 6 fields (`protocol`, `pairing_id`, `request_id`, `address`, `sig_scheme`, `proof_b64`).

public struct WalletLinkStartRequest: Codable, Sendable, Equatable {
    public let protocolId: String
    public let chainId: String
    public let network: String
    public let chainInstanceId: String
    public let walletAddress: String

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case chainId = "chain_id"
        case network = "network"
        case chainInstanceId = "chain_instance_id"
        case walletAddress = "wallet_address"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        chainId: String = WalletLinkConstants.supportedChainId,
        network: String = WalletLinkConstants.supportedNetwork,
        chainInstanceId: String,
        walletAddress: String
    ) {
        self.protocolId = protocolId
        self.chainId = chainId
        self.network = network
        self.chainInstanceId = chainInstanceId
        self.walletAddress = walletAddress
    }
}

public struct WalletLinkStartResponse: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String
    public let deviceCredential: String
    public let verificationCode: String
    public let expiresAtMs: Int64
    public let verificationOrigin: String
    public let chainId: String
    public let network: String
    public let chainInstanceId: String
    public let status: WalletLinkState

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
        case deviceCredential = "device_credential"
        case verificationCode = "verification_code"
        case expiresAtMs = "expires_at_ms"
        case verificationOrigin = "verification_origin"
        case chainId = "chain_id"
        case network = "network"
        case chainInstanceId = "chain_instance_id"
        case status = "status"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        pairingId: String,
        deviceCredential: String,
        verificationCode: String,
        expiresAtMs: Int64,
        verificationOrigin: String,
        chainId: String = WalletLinkConstants.supportedChainId,
        network: String = WalletLinkConstants.supportedNetwork,
        chainInstanceId: String,
        status: WalletLinkState = .pending
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
        self.deviceCredential = deviceCredential
        self.verificationCode = verificationCode
        self.expiresAtMs = expiresAtMs
        self.verificationOrigin = verificationOrigin
        self.chainId = chainId
        self.network = network
        self.chainInstanceId = chainInstanceId
        self.status = status
    }
}

public struct WalletLinkStatusRequest: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        pairingId: String
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
    }
}

public struct WalletLinkStatusResponse: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String
    public let status: WalletLinkState
    public let tradingEnabled: Bool
    public let proofProfileRatified: Bool
    public let expiresAtMs: Int64?
    public let accountRef: String?
    public let challenge: WalletLinkChallenge?
    /// Optional server-supplied message for byte-for-byte comparison ONLY;
    /// wallet NEVER signs opaque `signing_message` directly and fails closed on mismatch.
    public let signingMessage: String?

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
        case status = "status"
        case tradingEnabled = "trading_enabled"
        case proofProfileRatified = "proof_profile_ratified"
        case expiresAtMs = "expires_at_ms"
        case accountRef = "account_ref"
        case challenge = "challenge"
        case signingMessage = "signing_message"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        pairingId: String,
        status: WalletLinkState,
        tradingEnabled: Bool = false,
        proofProfileRatified: Bool = false,
        expiresAtMs: Int64? = nil,
        accountRef: String? = nil,
        challenge: WalletLinkChallenge? = nil,
        signingMessage: String? = nil
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
        self.status = status
        self.tradingEnabled = tradingEnabled
        self.proofProfileRatified = proofProfileRatified
        self.expiresAtMs = expiresAtMs
        self.accountRef = accountRef
        self.challenge = challenge
        self.signingMessage = signingMessage
    }
}

/// Exact 6-field proof request per `INT-02R`/`INT-02J` (`protocol`, `pairing_id`, `request_id`, `address`, `sig_scheme`, `proof_b64`).
public struct WalletLinkProofRequest: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String
    public let requestId: String
    public let address: String
    public let sigScheme: String
    public let proofB64: String

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
        case requestId = "request_id"
        case address = "address"
        case sigScheme = "sig_scheme"
        case proofB64 = "proof_b64"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        pairingId: String,
        requestId: String,
        address: String,
        sigScheme: String = WalletLinkConstants.sigSchemeBIP322SimpleP2WPKH,
        proofB64: String
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
        self.requestId = requestId
        self.address = address
        self.sigScheme = sigScheme
        self.proofB64 = proofB64
    }
}

public struct WalletLinkProofResponse: Codable, Sendable, Equatable {
    public let pairingId: String
    public let requestId: String
    public let address: String
    public let sigScheme: String
    public let proofB64: String
    public let status: WalletLinkState
    public let tradingEnabled: Bool
    public let verified: Bool
    public let gateStatus: String
    public let detail: String?

    enum CodingKeys: String, CodingKey {
        case pairingId = "pairing_id"
        case requestId = "request_id"
        case address = "address"
        case sigScheme = "sig_scheme"
        case proofB64 = "proof_b64"
        case status = "status"
        case tradingEnabled = "trading_enabled"
        case verified = "verified"
        case gateStatus = "gate_status"
        case detail = "detail"
    }

    public init(
        pairingId: String,
        requestId: String,
        address: String,
        sigScheme: String = WalletLinkConstants.sigSchemeBIP322SimpleP2WPKH,
        proofB64: String,
        status: WalletLinkState,
        tradingEnabled: Bool = false,
        verified: Bool = false,
        gateStatus: String = "UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE",
        detail: String? = nil
    ) {
        self.pairingId = pairingId
        self.requestId = requestId
        self.address = address
        self.sigScheme = sigScheme
        self.proofB64 = proofB64
        self.status = status
        self.tradingEnabled = tradingEnabled
        self.verified = verified
        self.gateStatus = gateStatus
        self.detail = detail
    }
}

public struct WalletLinkRevokeRequest: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String
    public let reason: String?

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
        case reason = "reason"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        pairingId: String,
        reason: String? = nil
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
        self.reason = reason
    }
}

public struct WalletLinkRevokeResponse: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String
    public let status: WalletLinkState
    public let revokedBy: String?
    public let preservedHistoricalBinding: String?
    public let newIntentsBlocked: Bool?

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
        case status = "status"
        case revokedBy = "revoked_by"
        case preservedHistoricalBinding = "preserved_historical_binding"
        case newIntentsBlocked = "new_intents_blocked"
    }

    public init(
        protocolId: String = WalletLinkConstants.protocolId,
        pairingId: String,
        status: WalletLinkState,
        revokedBy: String? = nil,
        preservedHistoricalBinding: String? = nil,
        newIntentsBlocked: Bool? = true
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
        self.status = status
        self.revokedBy = revokedBy
        self.preservedHistoricalBinding = preservedHistoricalBinding
        self.newIntentsBlocked = newIntentsBlocked
    }
}

// MARK: - Strict RFC 8785 Canonical JSON & Duplicate/Unknown Key Scanner

public enum WalletLinkCanonicalJSON {
    private static let allowedChallengeKeys: Set<String> = Set(WalletLinkChallenge.CodingKeys.allCases.map(\.rawValue))

    /// Strict decoder that rejects duplicate JSON keys, unknown keys, missing keys,
    /// floating-point `expires_at_ms`, and non-ASCII identifiers before returning `WalletLinkChallenge`.
    public static func decodeStrictChallenge(from data: Data) throws -> WalletLinkChallenge {
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw WalletLinkError.malformedSchema("Challenge payload is not valid UTF-8")
        }
        let scannedKeys = try scanTopLevelObjectKeysRejectingDuplicates(rawText)
        for key in scannedKeys {
            if !allowedChallengeKeys.contains(key) {
                throw WalletLinkError.unknownJSONKey(key)
            }
        }
        for required in allowedChallengeKeys where !scannedKeys.contains(required) {
            throw WalletLinkError.malformedSchema("Missing required challenge key: \(required)")
        }

        // Verify expires_at_ms is an exact integer (not a float/string/bool) in raw JSON.
        let obj = try JSONSerialization.jsonObject(with: data, options: [])
        guard let dict = obj as? [String: Any],
              let expNumber = dict["expires_at_ms"] as? NSNumber else {
            throw WalletLinkError.malformedSchema("expires_at_ms must be an exact integer")
        }
        let cfType = CFGetTypeID(expNumber)
        if cfType == CFBooleanGetTypeID() {
            throw WalletLinkError.malformedSchema("expires_at_ms cannot be a boolean")
        }
        let expDouble = expNumber.doubleValue
        let expInt = expNumber.int64Value
        if Double(expInt) != expDouble || expInt <= 0 || expInt > WalletLinkConstants.maxSafeIntegerMs {
            throw WalletLinkError.malformedSchema("expires_at_ms must be a safe positive integer")
        }

        do {
            return try JSONDecoder().decode(WalletLinkChallenge.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema(error.localizedDescription)
        }
    }

    /// Produces deterministic UTF-8 RFC 8785 canonical JSON for `WalletLinkChallenge` (exact 14 sorted keys per INT-02R).
    public static func canonicalJSONString(for challenge: WalletLinkChallenge) throws -> String {
        let fields: [(String, String)] = [
            ("account_ref", jsonEscapeString(challenge.accountRef)),
            ("chain_id", jsonEscapeString(challenge.chainId)),
            ("chain_instance_id", jsonEscapeString(challenge.chainInstanceId)),
            ("expires_at_ms", "\(challenge.expiresAtMs)"),
            ("network", jsonEscapeString(challenge.network)),
            ("nonce", jsonEscapeString(challenge.nonce)),
            ("operation", jsonEscapeString(challenge.operation)),
            ("origin", jsonEscapeString(challenge.origin)),
            ("pairing_id", jsonEscapeString(challenge.pairingId)),
            ("protocol", jsonEscapeString(challenge.protocolId)),
            ("purpose", jsonEscapeString(challenge.purpose)),
            ("request_id", jsonEscapeString(challenge.requestId)),
            ("scope", jsonEscapeString(challenge.scope)),
            ("wallet_address", jsonEscapeString(challenge.walletAddress))
        ]
        // Exact UTF-16 code unit lexicographical sort (RFC 8785 Section 3.2.3).
        let sorted = fields.sorted { lhs, rhs in
            lhs.0.utf16.lexicographicallyPrecedes(rhs.0.utf16)
        }
        let pairs = sorted.map { "\(jsonEscapeString($0.0)):\($0.1)" }
        return "{\(pairs.joined(separator: ","))}"
    }

    /// Produces exact domain-separated message: `sentinel-wallet-link/v1:address.prove\n<canonical-json>` (no trailing LF).
    public static func domainSeparatedMessage(for challenge: WalletLinkChallenge) throws -> String {
        let canonical = try canonicalJSONString(for: challenge)
        return WalletLinkConstants.domainPrefix + canonical
    }

    /// Verifies that an optional server-supplied `signing_message` matches the locally reconstructed
    /// domain-separated message byte-for-byte. Fails closed on any mismatch.
    public static func verifyOptionalServerSigningMessage(
        _ serverSigningMessage: String?,
        against challenge: WalletLinkChallenge
    ) throws -> String {
        let localMessage = try domainSeparatedMessage(for: challenge)
        if let serverMsg = serverSigningMessage {
            guard Data(serverMsg.utf8) == Data(localMessage.utf8) else {
                throw WalletLinkError.signingMessageMismatch
            }
        }
        return localMessage
    }

    /// Validates that `proofB64` is standard canonical padded base64 encoding a serialized
    /// BIP-322 simple P2WPKH two-item witness `[strict DER sig || 0x01, 33-byte compressed pubkey]`.
    public static func validateBIP322SimpleP2WPKHWitnessBase64(_ proofB64: String) throws -> Data {
        guard !proofB64.isEmpty, proofB64.count % 4 == 0,
              let decoded = Data(base64Encoded: proofB64),
              decoded.base64EncodedString() == proofB64 else {
            throw WalletLinkError.proofVerificationFailed("proof_b64 is not canonical padded base64")
        }
        let bytes = [UInt8](decoded)
        guard bytes.count >= 40, bytes[0] == 0x02 else {
            throw WalletLinkError.proofVerificationFailed("BIP-322 P2WPKH witness must contain exactly 2 stack items")
        }
        let sigLen = Int(bytes[1])
        guard sigLen >= 8, sigLen <= 73, 2 + sigLen + 1 <= bytes.count else {
            throw WalletLinkError.proofVerificationFailed("Invalid witness signature length")
        }
        let sigSlice = bytes[2..<(2 + sigLen)]
        guard sigSlice.first == 0x30, sigSlice.last == 0x01 else {
            throw WalletLinkError.proofVerificationFailed("Witness signature must be DER-encoded with SIGHASH_ALL (0x01)")
        }
        let pkIdx = 2 + sigLen
        let pkLen = Int(bytes[pkIdx])
        guard pkLen == 33, pkIdx + 1 + pkLen == bytes.count else {
            throw WalletLinkError.proofVerificationFailed("Witness pubkey must be a 33-byte compressed secp256k1 key with no trailing bytes")
        }
        let pkPrefix = bytes[pkIdx + 1]
        guard pkPrefix == 0x02 || pkPrefix == 0x03 else {
            throw WalletLinkError.proofVerificationFailed("Invalid compressed pubkey prefix")
        }
        return decoded
    }

    private static func jsonEscapeString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x08: out += "\\b"
            case 0x0C: out += "\\f"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x00...0x1F:
                out += String(format: "\\u%04x", scalar.value)
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
        return out
    }

    /// Scans a JSON object at top level, rejecting duplicate keys fail-closed.
    internal static func scanTopLevelObjectKeysRejectingDuplicates(_ json: String) throws -> [String] {
        let chars = Array(json.unicodeScalars)
        var i = 0

        func skipWS() {
            while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" || chars[i] == "\r") {
                i += 1
            }
        }

        func parseString() throws -> String {
            guard i < chars.count, chars[i] == "\"" else {
                throw WalletLinkError.malformedSchema("Expected JSON string")
            }
            i += 1
            var result = ""
            while i < chars.count {
                let c = chars[i]
                i += 1
                if c == "\"" {
                    return result
                }
                if c == "\\" {
                    guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated escape") }
                    let esc = chars[i]
                    i += 1
                    switch esc {
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "/": result.append("/")
                    case "b": result.append("\u{08}")
                    case "f": result.append("\u{0C}")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    case "u":
                        guard i + 4 <= chars.count else { throw WalletLinkError.malformedSchema("Invalid unicode escape") }
                        let hex = String(String.UnicodeScalarView(chars[i..<(i + 4)]))
                        guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else {
                            throw WalletLinkError.malformedSchema("Invalid unicode escape")
                        }
                        result.unicodeScalars.append(scalar)
                        i += 4
                    default:
                        throw WalletLinkError.malformedSchema("Invalid JSON escape")
                    }
                } else {
                    result.unicodeScalars.append(c)
                }
            }
            throw WalletLinkError.malformedSchema("Unterminated JSON string")
        }

        func skipValue() throws {
            skipWS()
            guard i < chars.count else { throw WalletLinkError.malformedSchema("Unexpected end of JSON") }
            switch chars[i] {
            case "\"":
                _ = try parseString()
            case "{":
                i += 1
                skipWS()
                if i < chars.count && chars[i] == "}" { i += 1; return }
                var nestedSeen = Set<String>()
                while true {
                    skipWS()
                    let k = try parseString()
                    if !nestedSeen.insert(k).inserted {
                        throw WalletLinkError.duplicateJSONKey(k)
                    }
                    skipWS()
                    guard i < chars.count && chars[i] == ":" else { throw WalletLinkError.malformedSchema("Expected ':'") }
                    i += 1
                    try skipValue()
                    skipWS()
                    guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated object") }
                    if chars[i] == "}" { i += 1; return }
                    guard chars[i] == "," else { throw WalletLinkError.malformedSchema("Expected ',' or '}'") }
                    i += 1
                }
            case "[":
                i += 1
                skipWS()
                if i < chars.count && chars[i] == "]" { i += 1; return }
                while true {
                    try skipValue()
                    skipWS()
                    guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated array") }
                    if chars[i] == "]" { i += 1; return }
                    guard chars[i] == "," else { throw WalletLinkError.malformedSchema("Expected ',' or ']'") }
                    i += 1
                }
            default:
                while i < chars.count && chars[i] != "," && chars[i] != "}" && chars[i] != "]" && chars[i] != " " && chars[i] != "\n" && chars[i] != "\r" && chars[i] != "\t" {
                    i += 1
                }
            }
        }

        skipWS()
        guard i < chars.count && chars[i] == "{" else {
            throw WalletLinkError.malformedSchema("Top-level JSON must be an object")
        }
        i += 1
        skipWS()
        var keys: [String] = []
        var seen = Set<String>()
        if i < chars.count && chars[i] == "}" {
            return keys
        }
        while true {
            skipWS()
            let key = try parseString()
            if !seen.insert(key).inserted {
                throw WalletLinkError.duplicateJSONKey(key)
            }
            keys.append(key)
            skipWS()
            guard i < chars.count && chars[i] == ":" else {
                throw WalletLinkError.malformedSchema("Expected ':' after key")
            }
            i += 1
            try skipValue()
            skipWS()
            guard i < chars.count else {
                throw WalletLinkError.malformedSchema("Unterminated JSON object")
            }
            if chars[i] == "}" {
                i += 1
                break
            }
            guard chars[i] == "," else {
                throw WalletLinkError.malformedSchema("Expected ',' or '}'")
            }
            i += 1
        }
        skipWS()
        guard i == chars.count else {
            throw WalletLinkError.malformedSchema("Trailing bytes after JSON object")
        }
        return keys
    }

    /// Extracts the exact original raw JSON object slice for a top-level key (e.g., `"challenge"`)
    /// directly from raw UTF-8 text without `JSONSerialization` round-tripping.
    /// Returns `nil` if the key is absent or its value is `null`. Throws if duplicate keys exist anywhere.
    internal static func extractRawNestedObjectSlice(from json: String, key targetKey: String) throws -> String? {
        // First pass: strictly reject duplicate keys at EVERY nesting level in original raw bytes.
        _ = try scanTopLevelObjectKeysRejectingDuplicates(json)

        let chars = Array(json.unicodeScalars)
        var i = 0

        func skipWS() {
            while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" || chars[i] == "\r") {
                i += 1
            }
        }

        func parseString() throws -> String {
            guard i < chars.count, chars[i] == "\"" else {
                throw WalletLinkError.malformedSchema("Expected JSON string")
            }
            i += 1
            var result = ""
            while i < chars.count {
                let c = chars[i]
                i += 1
                if c == "\"" { return result }
                if c == "\\" {
                    guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated escape") }
                    let esc = chars[i]
                    i += 1
                    switch esc {
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "/": result.append("/")
                    case "b": result.append("\u{08}")
                    case "f": result.append("\u{0C}")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    case "u":
                        guard i + 4 <= chars.count else { throw WalletLinkError.malformedSchema("Invalid unicode escape") }
                        let hex = String(String.UnicodeScalarView(chars[i..<(i + 4)]))
                        guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else {
                            throw WalletLinkError.malformedSchema("Invalid unicode escape")
                        }
                        result.unicodeScalars.append(scalar)
                        i += 4
                    default:
                        throw WalletLinkError.malformedSchema("Invalid JSON escape")
                    }
                } else {
                    result.unicodeScalars.append(c)
                }
            }
            throw WalletLinkError.malformedSchema("Unterminated JSON string")
        }

        func skipValue() throws -> (Int, Int) {
            skipWS()
            let start = i
            guard i < chars.count else { throw WalletLinkError.malformedSchema("Unexpected end of JSON") }
            switch chars[i] {
            case "\"":
                _ = try parseString()
            case "{":
                i += 1
                skipWS()
                if i < chars.count && chars[i] == "}" { i += 1; return (start, i) }
                while true {
                    skipWS()
                    _ = try parseString()
                    skipWS()
                    guard i < chars.count && chars[i] == ":" else { throw WalletLinkError.malformedSchema("Expected ':'") }
                    i += 1
                    _ = try skipValue()
                    skipWS()
                    guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated object") }
                    if chars[i] == "}" { i += 1; break }
                    guard chars[i] == "," else { throw WalletLinkError.malformedSchema("Expected ',' or '}'") }
                    i += 1
                }
            case "[":
                i += 1
                skipWS()
                if i < chars.count && chars[i] == "]" { i += 1; return (start, i) }
                while true {
                    _ = try skipValue()
                    skipWS()
                    guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated array") }
                    if chars[i] == "]" { i += 1; break }
                    guard chars[i] == "," else { throw WalletLinkError.malformedSchema("Expected ',' or ']'") }
                    i += 1
                }
            default:
                while i < chars.count && chars[i] != "," && chars[i] != "}" && chars[i] != "]" && chars[i] != " " && chars[i] != "\n" && chars[i] != "\r" && chars[i] != "\t" {
                    i += 1
                }
            }
            return (start, i)
        }

        skipWS()
        guard i < chars.count && chars[i] == "{" else {
            throw WalletLinkError.malformedSchema("Top-level JSON must be an object")
        }
        i += 1
        skipWS()
        if i < chars.count && chars[i] == "}" { return nil }
        while true {
            skipWS()
            let key = try parseString()
            skipWS()
            guard i < chars.count && chars[i] == ":" else {
                throw WalletLinkError.malformedSchema("Expected ':' after key")
            }
            i += 1
            let (valStart, valEnd) = try skipValue()
            if key == targetKey {
                let slice = String(String.UnicodeScalarView(chars[valStart..<valEnd]))
                if slice == "null" { return nil }
                guard slice.first == "{" else {
                    throw WalletLinkError.malformedSchema("Field '\(targetKey)' must be a JSON object or null")
                }
                return slice
            }
            skipWS()
            guard i < chars.count else { throw WalletLinkError.malformedSchema("Unterminated JSON object") }
            if chars[i] == "}" { break }
            guard chars[i] == "," else { throw WalletLinkError.malformedSchema("Expected ',' or '}'") }
            i += 1
        }
        return nil
    }
}

// MARK: - Strict Activation-Only URL Parser

public enum WalletLinkActivationURL {
    /// Parses an optional activation-only launch URL (`sentinelwallet://wallet-link`).
    /// Strictly rejects any URL carrying query parameters, credentials, fragments, signing payloads, or arbitrary paths.
    public static func validateActivationOnly(_ url: URL) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw WalletLinkError.activationURLRejected("Malformed URL")
        }
        guard components.scheme?.lowercased() == WalletLinkConstants.activationURLScheme else {
            throw WalletLinkError.activationURLRejected("Unsupported scheme")
        }
        guard components.host?.lowercased() == WalletLinkConstants.activationURLHost else {
            throw WalletLinkError.activationURLRejected("Unsupported host")
        }
        guard components.user == nil && components.password == nil && components.port == nil else {
            throw WalletLinkError.activationURLRejected("Credentials or port forbidden in activation URL")
        }
        guard components.path.isEmpty || components.path == "/" else {
            throw WalletLinkError.activationURLRejected("Arbitrary path forbidden in activation URL")
        }
        guard (components.queryItems == nil || components.queryItems?.isEmpty == true) && components.query == nil else {
            throw WalletLinkError.activationURLRejected("Query parameters/secrets/payloads forbidden in activation URL")
        }
        guard components.fragment == nil else {
            throw WalletLinkError.activationURLRejected("Fragment payloads forbidden in activation URL")
        }
    }
}
