import Foundation
import CryptoKit

/// Errors for offline, non-authoritative, non-spending `INT-04AW` settlement-plan preflight verification.
public enum SettlementPreflightError: Error, LocalizedError, Sendable, Equatable {
    case invalidHex(String)
    case invalidPubkey(String)
    case invalidLocktime(String)
    case invalidAnchor(String)
    case sameChainAnchorForbidden
    case previewDigestSubstitutionForbidden
    case canonicalDigestMismatch(expected: String, computed: String)
    case economicPolicyViolation(String)
    case bech32EncodingFailed(String)
    case fixtureHashMismatch(expected: String, actual: String)
    case fixtureConformanceMismatch(String)
    case invalidScopeFlag(String)
    case curveValidatorUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidHex(let m): return "Invalid hex in settlement preflight: \(m)"
        case .invalidPubkey(let m): return "Invalid compressed secp256k1 pubkey: \(m)"
        case .invalidLocktime(let m): return "Invalid HTLC block locktime: \(m)"
        case .invalidAnchor(let m): return "Invalid fork/checkpoint anchor: \(m)"
        case .sameChainAnchorForbidden: return "BTCB2 and BTC fork anchors must be strictly distinct non-genesis hashes."
        case .previewDigestSubstitutionForbidden: return "INT-03 JSON preview intent_sha256 cannot be substituted for binary CanonicalHtlcSwapIntent digest."
        case .canonicalDigestMismatch(let exp, let comp): return "Canonical HTLC intent digest mismatch: expected \(exp), computed \(comp)"
        case .economicPolicyViolation(let m): return "Settlement preflight economic/policy violation: \(m)"
        case .bech32EncodingFailed(let m): return "Bech32 P2WSH encoding failed: \(m)"
        case .fixtureHashMismatch(let exp, let act): return "Unsigned settlement fixture SHA-256 mismatch: expected \(exp), got \(act)"
        case .fixtureConformanceMismatch(let m): return "Unsigned settlement fixture conformance mismatch: \(m)"
        case .invalidScopeFlag(let m): return "Invalid or unsafe scope flag in settlement preflight fixture: \(m)"
        case .curveValidatorUnavailable: return "secp256k1 on-curve public-key validator is unavailable; failing closed."
        }
    }
}

/// Pure offline, non-authoritative, non-spending BTCB2-side settlement preflight report (`INT-04AW`).
/// Never signs, funds, broadcasts, exports keys, or claims BTC-chain verification.
public struct OfflineBTCB2SettlementPlanReport: Sendable, Equatable {
    public let settlementId: String
    public let participantRole: TradePreviewParticipantRole
    public let btcb2ForkAnchor: String
    public let btcForkAnchor: String
    public let canonicalSerializedBytesLen: Int
    public let canonicalSerializedBytesHex: String
    public let canonicalIntentDigestHex: String
    public let makerAuthPrehashHex: String
    public let takerAuthPrehashHex: String
    public let makerAuthPubkeyHex: String
    public let takerAuthPubkeyHex: String
    public let btcb2WitnessScriptHex: String
    public let btcb2P2WSHScriptPubKeyHex: String
    public let btcb2P2WSHRegtestAddress: String
    public let btcWitnessScriptHex: String
    public let btcP2WSHScriptPubKeyHex: String
    public let btcP2WSHRegtestAddress: String

    /// Hardcoded offline non-authoritative safety & boundary invariants.
    public let isNonAuthoritative: Bool = true
    public let canSignOrBroadcast: Bool = false
    /// Authenticated upstream `bitcoin-core/secp256k1` v0.8.0 `secp256k1_ec_pubkey_parse`-only validation enabled (`INT-04QW` H2).
    /// Remains strictly offline, non-authoritative, and non-executing (zero signing/broadcast/network authority).
    public let secp256k1CurvePointValidationAvailable: Bool = true
    public let conformanceClassification: String = "OFFLINE_NONAUTHORITATIVE_WITH_CURVE_POINT_VALIDATION"
    public let btcChainVerificationStatus: String = "EXTERNAL_UNAVAILABLE_SEPARATE_BTC_WALLET_REQUIRED"
    public let roleKeyOwnershipNote: String = "Existing participant_auth.rs binds MAKER to btcb2_refund_pubkey_hex and TAKER to btc_refund_pubkey_hex; a BTCB2 key does NOT prove BTC wallet ownership."
}

/// Independent offline Swift verifier mirroring frozen Exchange `htlc_contract.rs` and `participant_auth.rs`
/// (`070c758552ce39e2524ed90076b820003cebb4ff`).
/// Purely deterministic offline math — ZERO RPC, ZERO network ingress/egress, ZERO signing, ZERO key export.
public enum SettlementPreflightVerifier {
    public static let canonicalIntentDomainTag = "SENTINEL_CANONICAL_HTLC_SWAP_INTENT_V1"
    public static let participantAuthDomainTag = "SENTINEL_HTLC_INTENT_AUTH_V1"

    /// Minimal Bitcoin CScriptNum push encoding for positive block locktime (`1 <= n < 500_000_000`),
    /// byte-exact match to `htlc_contract.rs::encode_minimal_script_num_push`.
    public static func encodeMinimalScriptNumPush(_ n: UInt32) throws -> Data {
        guard n >= 1 && n < 500_000_000 else {
            throw SettlementPreflightError.invalidLocktime("block locktime must be in 1..<500_000_000 (got \(n))")
        }
        if n <= 16 {
            return Data([UInt8(0x50 + n)])
        }
        var num: [UInt8] = []
        var v = n
        while v > 0 {
            num.append(UInt8(v & 0xff))
            v >>= 8
        }
        if (num[num.count - 1] & 0x80) != 0 {
            num.append(0x00)
        }
        var out = Data(capacity: 1 + num.count)
        out.append(UInt8(num.count))
        out.append(contentsOf: num)
        return out
    }

    /// Builds the exact canonical 13-op P2WSH HTLC witnessScript matching `htlc_contract.rs`:
    /// `OP_IF OP_SHA256 <32B hashlock> OP_EQUALVERIFY <33B claim_pk> OP_CHECKSIG OP_ELSE <locktime> OP_CLTV OP_DROP <33B refund_pk> OP_CHECKSIG OP_ENDIF`
    public static func buildCanonical13OpP2WSHHtlcScript(
        hashlockHex: String,
        claimPubkeyHex: String,
        refundPubkeyHex: String,
        locktimeBlocks: UInt32
    ) throws -> Data {
        let hashlock = try hexToData(hashlockHex)
        guard hashlock.count == 32 else {
            throw SettlementPreflightError.invalidHex("hashlock must be 32 bytes")
        }
        let claimPK = try hexToData(claimPubkeyHex)
        let refundPK = try hexToData(refundPubkeyHex)
        guard claimPK.count == 33 && (claimPK[0] == 0x02 || claimPK[0] == 0x03),
              Secp256k1PubkeyValidator.isValidCompressedPubkey(claimPK) else {
            throw SettlementPreflightError.invalidPubkey("claim_pubkey must be a valid on-curve 33-byte compressed secp256k1 pubkey")
        }
        guard refundPK.count == 33 && (refundPK[0] == 0x02 || refundPK[0] == 0x03),
              Secp256k1PubkeyValidator.isValidCompressedPubkey(refundPK) else {
            throw SettlementPreflightError.invalidPubkey("refund_pubkey must be a valid on-curve 33-byte compressed secp256k1 pubkey")
        }
        let lockPush = try encodeMinimalScriptNumPush(locktimeBlocks)

        var script = Data(capacity: 110)
        script.append(0x63) // OP_IF
        script.append(0xa8) // OP_SHA256
        script.append(0x20) // PUSH 32
        script.append(hashlock)
        script.append(0x88) // OP_EQUALVERIFY
        script.append(0x21) // PUSH 33
        script.append(claimPK)
        script.append(0xac) // OP_CHECKSIG
        script.append(0x67) // OP_ELSE
        script.append(lockPush)
        script.append(0xb1) // OP_CHECKLOCKTIMEVERIFY
        script.append(0x75) // OP_DROP
        script.append(0x21) // PUSH 33
        script.append(refundPK)
        script.append(0xac) // OP_CHECKSIG
        script.append(0x68) // OP_ENDIF
        return script
    }

    public static func p2wshScriptPubKeyHex(witnessScript: Data) -> String {
        let sh = Data(SHA256.hash(data: witnessScript))
        var spk = Data(capacity: 34)
        spk.append(0x00)
        spk.append(0x20)
        spk.append(sh)
        return dataToHex(spk)
    }

    public static func p2wshRegtestAddress(witnessScript: Data) throws -> String {
        let sh = Array(SHA256.hash(data: witnessScript))
        return try encodeSegWitV0Bech32(hrp: "bcrt", program: sh)
    }

    /// Reproduces the exact binary length-prefixed preimage bytes hashed by `htlc_contract.rs::canonical_digest_hex`.
    public static func canonicalIntentSerializedBytes(
        intent: CanonicalIntentProjectionV1,
        btcb2ForkAnchor: String,
        btcForkAnchor: String
    ) throws -> Data {
        guard WalletLinkConstants.isValidChainInstanceId(btcb2ForkAnchor) else {
            throw SettlementPreflightError.invalidAnchor("BTCB2 fork anchor must be 64 lowercase hex non-genesis hash")
        }
        guard WalletLinkConstants.isValidChainInstanceId(btcForkAnchor) else {
            throw SettlementPreflightError.invalidAnchor("BTC fork anchor must be 64 lowercase hex non-genesis hash")
        }
        guard btcb2ForkAnchor != btcForkAnchor else {
            throw SettlementPreflightError.sameChainAnchorForbidden
        }
        do {
            try intent.validateEconomicPolicy()
        } catch {
            throw SettlementPreflightError.economicPolicyViolation(error.localizedDescription)
        }
        guard let b2Lock = UInt32(exactly: intent.btcb2RefundLocktimeBlocks),
              let btcLock = UInt32(exactly: intent.btcRefundLocktimeBlocks) else {
            throw SettlementPreflightError.invalidLocktime("Locktime out of UInt32 range")
        }
        let b2Script = try buildCanonical13OpP2WSHHtlcScript(
            hashlockHex: intent.hashlockHex,
            claimPubkeyHex: intent.btcb2ClaimPubkeyHex,
            refundPubkeyHex: intent.btcb2RefundPubkeyHex,
            locktimeBlocks: b2Lock
        )
        let btcScript = try buildCanonical13OpP2WSHHtlcScript(
            hashlockHex: intent.hashlockHex,
            claimPubkeyHex: intent.btcClaimPubkeyHex,
            refundPubkeyHex: intent.btcRefundPubkeyHex,
            locktimeBlocks: btcLock
        )

        var buf = Data(capacity: 1120)
        appendLP(&buf, Data(canonicalIntentDomainTag.utf8))
        appendLP(&buf, Data(intent.settlementId.utf8))
        appendLP(&buf, Data(intent.marketId.utf8))
        appendLP(&buf, Data(intent.policyVersion.utf8))
        appendLP(&buf, Data(btcb2ForkAnchor.utf8))
        appendLP(&buf, Data(btcForkAnchor.utf8))
        appendLP(&buf, Data(intent.makerId.utf8))
        appendLP(&buf, Data(intent.takerId.utf8))
        appendU64BE(&buf, UInt64(intent.qty.qtyLots))
        appendU64BE(&buf, UInt64(intent.qty.priceTicks))
        appendU128BE(&buf, UInt64(intent.qty.baseAtomic))
        appendU128BE(&buf, UInt64(intent.qty.quoteAtomic))
        appendLP(&buf, Data(intent.hashlockHex.utf8))
        appendLP(&buf, b2Script)
        appendLP(&buf, btcScript)
        appendLP(&buf, Data(intent.btcb2ClaimDestAddr.utf8))
        appendLP(&buf, Data(intent.btcb2RefundDestAddr.utf8))
        appendLP(&buf, Data(intent.btcClaimDestAddr.utf8))
        appendLP(&buf, Data(intent.btcRefundDestAddr.utf8))
        appendU32BE(&buf, b2Lock)
        appendU64BE(&buf, UInt64(intent.btcb2ExpectedDeadlineUnixS))
        appendU32BE(&buf, btcLock)
        appendU64BE(&buf, UInt64(intent.btcExpectedDeadlineUnixS))
        appendU128BE(&buf, UInt64(intent.btcb2MaxFeePerPhaseSats))
        appendU128BE(&buf, UInt64(intent.btcb2MaxFeeCumulativeSats))
        appendU128BE(&buf, UInt64(intent.btcb2RecoveryReserveSats))
        appendU128BE(&buf, UInt64(intent.btcMaxFeePerPhaseSats))
        appendU128BE(&buf, UInt64(intent.btcMaxFeeCumulativeSats))
        appendU128BE(&buf, UInt64(intent.btcRecoveryReserveSats))
        appendU32BE(&buf, UInt32(intent.authorizedBtcb2FunderSpks.count))
        for spk in intent.authorizedBtcb2FunderSpks {
            appendLP(&buf, Data(spk.utf8))
        }
        appendU32BE(&buf, UInt32(intent.authorizedBtcFunderSpks.count))
        for spk in intent.authorizedBtcFunderSpks {
            appendLP(&buf, Data(spk.utf8))
        }
        return buf
    }

    /// Reproduces exact binary length-prefixed SHA-256 digest matching `htlc_contract.rs::canonical_digest_hex`.
    public static func canonicalIntentDigestHex(
        intent: CanonicalIntentProjectionV1,
        btcb2ForkAnchor: String,
        btcForkAnchor: String
    ) throws -> String {
        let preimage = try canonicalIntentSerializedBytes(
            intent: intent,
            btcb2ForkAnchor: btcb2ForkAnchor,
            btcForkAnchor: btcForkAnchor
        )
        return dataToHex(Data(SHA256.hash(data: preimage)))
    }

    /// Reproduces exact 32-byte tagged role prehash matching `participant_auth.rs::intent_authorization_prehash`.
    public static func roleAuthorizationPrehashHex(
        role: TradePreviewParticipantRole,
        canonicalIntentDigestHex: String
    ) throws -> String {
        guard canonicalIntentDigestHex.utf8.count == 64 else {
            throw SettlementPreflightError.invalidHex("canonicalIntentDigestHex must be 64 lowercase hex chars")
        }
        let roleTag = (role == .maker) ? "MAKER" : "TAKER"
        let tag = Data(SHA256.hash(data: Data(participantAuthDomainTag.utf8)))
        var msg = Data(capacity: 128)
        msg.append(tag)
        msg.append(tag)
        msg.append(Data(roleTag.utf8))
        msg.append(0x00)
        msg.append(Data(canonicalIntentDigestHex.utf8))
        return dataToHex(Data(SHA256.hash(data: msg)))
    }

    /// Verifies an unsigned BTCB2-side settlement plan offline, rejecting preview-digest substitution,
    /// wrong/shared/genesis anchors, digest mismatch, and any economic/policy violation.
    public static func verifyUnsignedBTCB2SettlementPlan(
        intent: CanonicalIntentProjectionV1,
        btcb2ForkAnchor: String,
        btcForkAnchor: String,
        participantRole: TradePreviewParticipantRole,
        claimedCanonicalDigestHex: String? = nil,
        previewIntentSHA256Hex: String? = nil
    ) throws -> OfflineBTCB2SettlementPlanReport {
        try verifyUnsignedBTCB2SettlementPlanInternal(
            intent: intent,
            btcb2ForkAnchor: btcb2ForkAnchor,
            btcForkAnchor: btcForkAnchor,
            participantRole: participantRole,
            claimedCanonicalDigestHex: claimedCanonicalDigestHex,
            previewIntentSHA256Hex: previewIntentSHA256Hex,
            curvePointValidator: Secp256k1PubkeyValidator.isValidCompressedPubkeyHex
        )
    }

    internal static func verifyUnsignedBTCB2SettlementPlanInternal(
        intent: CanonicalIntentProjectionV1,
        btcb2ForkAnchor: String,
        btcForkAnchor: String,
        participantRole: TradePreviewParticipantRole,
        claimedCanonicalDigestHex: String? = nil,
        previewIntentSHA256Hex: String? = nil,
        curvePointValidator: ((String) -> Bool)?
    ) throws -> OfflineBTCB2SettlementPlanReport {
        guard let validateCurvePoint = curvePointValidator else {
            throw SettlementPreflightError.curveValidatorUnavailable
        }
        for (label, pkHex) in [
            ("btcb2_claim_pubkey_hex", intent.btcb2ClaimPubkeyHex),
            ("btcb2_refund_pubkey_hex", intent.btcb2RefundPubkeyHex),
            ("btc_claim_pubkey_hex", intent.btcClaimPubkeyHex),
            ("btc_refund_pubkey_hex", intent.btcRefundPubkeyHex)
        ] {
            guard validateCurvePoint(pkHex) else {
                throw SettlementPreflightError.invalidPubkey("\(label) is not a valid on-curve compressed secp256k1 public key")
            }
        }
        if let claimed = claimedCanonicalDigestHex, let previewDigest = previewIntentSHA256Hex,
           claimed.lowercased() == previewDigest.lowercased() {
            throw SettlementPreflightError.previewDigestSubstitutionForbidden
        }
        let preimage = try canonicalIntentSerializedBytes(
            intent: intent,
            btcb2ForkAnchor: btcb2ForkAnchor,
            btcForkAnchor: btcForkAnchor
        )
        let computedDigest = dataToHex(Data(SHA256.hash(data: preimage)))
        if let claimed = claimedCanonicalDigestHex, claimed.lowercased() != computedDigest {
            throw SettlementPreflightError.canonicalDigestMismatch(expected: claimed.lowercased(), computed: computedDigest)
        }
        let makerPrehash = try roleAuthorizationPrehashHex(role: .maker, canonicalIntentDigestHex: computedDigest)
        let takerPrehash = try roleAuthorizationPrehashHex(role: .taker, canonicalIntentDigestHex: computedDigest)

        let b2Script = try buildCanonical13OpP2WSHHtlcScript(
            hashlockHex: intent.hashlockHex,
            claimPubkeyHex: intent.btcb2ClaimPubkeyHex,
            refundPubkeyHex: intent.btcb2RefundPubkeyHex,
            locktimeBlocks: UInt32(intent.btcb2RefundLocktimeBlocks)
        )
        let btcScript = try buildCanonical13OpP2WSHHtlcScript(
            hashlockHex: intent.hashlockHex,
            claimPubkeyHex: intent.btcClaimPubkeyHex,
            refundPubkeyHex: intent.btcRefundPubkeyHex,
            locktimeBlocks: UInt32(intent.btcRefundLocktimeBlocks)
        )

        return OfflineBTCB2SettlementPlanReport(
            settlementId: intent.settlementId,
            participantRole: participantRole,
            btcb2ForkAnchor: btcb2ForkAnchor,
            btcForkAnchor: btcForkAnchor,
            canonicalSerializedBytesLen: preimage.count,
            canonicalSerializedBytesHex: dataToHex(preimage),
            canonicalIntentDigestHex: computedDigest,
            makerAuthPrehashHex: makerPrehash,
            takerAuthPrehashHex: takerPrehash,
            makerAuthPubkeyHex: intent.btcb2RefundPubkeyHex,
            takerAuthPubkeyHex: intent.btcRefundPubkeyHex,
            btcb2WitnessScriptHex: dataToHex(b2Script),
            btcb2P2WSHScriptPubKeyHex: p2wshScriptPubKeyHex(witnessScript: b2Script),
            btcb2P2WSHRegtestAddress: try p2wshRegtestAddress(witnessScript: b2Script),
            btcWitnessScriptHex: dataToHex(btcScript),
            btcP2WSHScriptPubKeyHex: p2wshScriptPubKeyHex(witnessScript: btcScript),
            btcP2WSHRegtestAddress: try p2wshRegtestAddress(witnessScript: btcScript)
        )
    }

    /// Strict AST-only conformance entrypoint (`INT-04ACW` W1).
    /// Zero `JSONSerialization` bridging — rejects unknown/duplicate keys at every nesting depth and
    /// strictly rejects numeric-to-bool coercion (e.g., `1` for `true` or `0` for `false`).
    public static func verifyConformanceFixture(
        rawFixtureData: Data,
        expectedFixtureSHA256Hex: String,
        expectedBTCB2ForkAnchor: String,
        expectedBTCForkAnchor: String,
        expectedRole: TradePreviewParticipantRole,
        expectedCanonicalDigestHex: String,
        expectedSerializedBytesHex: String? = nil
    ) throws -> OfflineBTCB2SettlementPlanReport {
        let actualSHA = dataToHex(Data(SHA256.hash(data: rawFixtureData)))
        guard actualSHA == expectedFixtureSHA256Hex.lowercased() else {
            throw SettlementPreflightError.fixtureHashMismatch(expected: expectedFixtureSHA256Hex.lowercased(), actual: actualSHA)
        }
        let ast = try TradePreviewCanonicalJSON.parseStrict(from: rawFixtureData)
        let root = try strictObjectMap(ast, context: "fixture root")

        // Strict typed scope flags (exact .bool / .string AST nodes — zero numeric-bool coercion!)
        guard try strictString(root, "scope") == "OFFLINE_NONSPENDING_PREFLIGHT_ONLY",
              try strictBool(root, "unsigned_only") == true,
              try strictBool(root, "authoritative") == false,
              try strictBool(root, "proof_profile_ratified") == false,
              try strictBool(root, "trading_enabled") == false,
              try strictBool(root, "contains_secrets_or_private_keys") == false,
              try strictString(root, "network") == "regtest",
              try strictString(root, "expected_bech32_hrp") == "bcrt" else {
            throw SettlementPreflightError.invalidScopeFlag("Mandatory offline non-spending scope/authority flags failed")
        }

        let anchors = try strictObjectMap(try requireField(root, "fork_anchors"), context: "fork_anchors")
        let b2Anchor = try strictString(anchors, "btcb2_fork_anchor_hash")
        let btcAnchor = try strictString(anchors, "btc_fork_anchor_hash")
        guard b2Anchor == expectedBTCB2ForkAnchor.lowercased(),
              btcAnchor == expectedBTCForkAnchor.lowercased() else {
            throw SettlementPreflightError.invalidAnchor("Fixture fork_anchors do not match trusted expected anchors")
        }

        let intentVal = try requireField(root, "intent")
        let intent = try decodeStrictIntent(fromAST: intentVal)

        let derived = try strictObjectMap(try requireField(root, "derived"), context: "derived")
        let fixtureDigest = try strictString(derived, "canonical_intent_digest_hex")
        let previewDigest = try strictString(derived, "preview_intent_json_sha256_hex")
        let b2Leg = try strictObjectMap(try requireField(derived, "btcb2_leg"), context: "derived.btcb2_leg")
        let btcLeg = try strictObjectMap(try requireField(derived, "btc_leg"), context: "derived.btc_leg")
        let prehashes = try strictObjectMap(try requireField(derived, "role_authorization_prehashes"), context: "derived.role_authorization_prehashes")
        guard try strictBool(prehashes, "signatures_included") == false else {
            throw SettlementPreflightError.invalidScopeFlag("signatures_included must be false")
        }
        guard fixtureDigest == expectedCanonicalDigestHex.lowercased() else {
            throw SettlementPreflightError.canonicalDigestMismatch(expected: expectedCanonicalDigestHex.lowercased(), computed: fixtureDigest)
        }

        let report = try verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: expectedBTCB2ForkAnchor.lowercased(),
            btcForkAnchor: expectedBTCForkAnchor.lowercased(),
            participantRole: expectedRole,
            claimedCanonicalDigestHex: expectedCanonicalDigestHex.lowercased(),
            previewIntentSHA256Hex: previewDigest
        )

        if let expectedBytes = expectedSerializedBytesHex {
            guard report.canonicalSerializedBytesHex == expectedBytes.lowercased() else {
                throw SettlementPreflightError.fixtureConformanceMismatch("Full canonical serialized preimage bytes mismatch")
            }
        }
        guard try strictString(b2Leg, "witness_script_hex") == report.btcb2WitnessScriptHex,
              try strictString(b2Leg, "p2wsh_script_pubkey_hex") == report.btcb2P2WSHScriptPubKeyHex,
              try strictString(b2Leg, "p2wsh_address_bcrt") == report.btcb2P2WSHRegtestAddress else {
            throw SettlementPreflightError.fixtureConformanceMismatch("BTCB2 leg derived script/SPK/address mismatch")
        }
        guard try strictString(btcLeg, "witness_script_hex") == report.btcWitnessScriptHex,
              try strictString(btcLeg, "p2wsh_script_pubkey_hex") == report.btcP2WSHScriptPubKeyHex,
              try strictString(btcLeg, "p2wsh_address_bcrt") == report.btcP2WSHRegtestAddress else {
            throw SettlementPreflightError.fixtureConformanceMismatch("BTC leg derived script/SPK/address mismatch")
        }
        guard try strictString(prehashes, "maker_prehash_hex") == report.makerAuthPrehashHex,
              try strictString(prehashes, "taker_prehash_hex") == report.takerAuthPrehashHex,
              try strictString(prehashes, "maker_verifying_pubkey_hex") == report.makerAuthPubkeyHex,
              try strictString(prehashes, "taker_verifying_pubkey_hex") == report.takerAuthPubkeyHex else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Role prehash or verifying pubkey mapping mismatch")
        }
        return report
    }

    /// Strict AST-only conformance verifier for Exchange's supplemental distinct-four-key + full-bytes fixture (`INT-04ACW` W1).
    public static func verifySupplementalFourKeyFixture(
        rawSupplementalData: Data,
        expectedSupplementalSHA256Hex: String,
        expectedGoldenSHA256Hex: String,
        expectedGoldenSerializedBytesLen: Int,
        expectedFourKeySerializedBytesLen: Int,
        expectedFourKeyCanonicalDigestHex: String,
        expectedRole: TradePreviewParticipantRole
    ) throws -> (goldenBytesHex: String, fourKeyReport: OfflineBTCB2SettlementPlanReport) {
        let actualSHA = dataToHex(Data(SHA256.hash(data: rawSupplementalData)))
        guard actualSHA == expectedSupplementalSHA256Hex.lowercased() else {
            throw SettlementPreflightError.fixtureHashMismatch(expected: expectedSupplementalSHA256Hex.lowercased(), actual: actualSHA)
        }
        let ast = try TradePreviewCanonicalJSON.parseStrict(from: rawSupplementalData)
        let root = try strictObjectMap(ast, context: "supplemental fixture root")

        guard try strictString(root, "scope") == "OFFLINE_NONSPENDING_PREFLIGHT_ONLY",
              try strictBool(root, "unsigned_only") == true,
              try strictBool(root, "authoritative") == false,
              try strictBool(root, "proof_profile_ratified") == false,
              try strictBool(root, "trading_enabled") == false,
              try strictBool(root, "contains_secrets_or_private_keys") == false,
              try strictString(root, "immutable_golden_fixture_sha256") == expectedGoldenSHA256Hex.lowercased() else {
            throw SettlementPreflightError.invalidScopeFlag("Supplemental fixture mandatory scope/authority flags failed")
        }

        let goldenBytesObj = try strictObjectMap(try requireField(root, "golden_fixture_canonical_bytes"), context: "golden_fixture_canonical_bytes")
        let goldenLen = try strictInt(goldenBytesObj, "canonical_serialized_bytes_len")
        let goldenBytesHex = try strictString(goldenBytesObj, "canonical_serialized_bytes_hex")
        guard Int(goldenLen) == expectedGoldenSerializedBytesLen, goldenBytesHex.count == expectedGoldenSerializedBytesLen * 2 else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Golden canonical serialized bytes length mismatch")
        }

        let fourKeyObj = try strictObjectMap(try requireField(root, "four_key_vector"), context: "four_key_vector")
        let fkAnchors = try strictObjectMap(try requireField(fourKeyObj, "fork_anchors"), context: "four_key_vector.fork_anchors")
        let b2Anchor = try strictString(fkAnchors, "btcb2_fork_anchor_hash")
        let btcAnchor = try strictString(fkAnchors, "btc_fork_anchor_hash")

        let fkIntent = try decodeStrictIntent(fromAST: try requireField(fourKeyObj, "intent"))
        // Enforce all 4 participant pubkeys are strictly distinct in the 4-key vector
        let fourPubkeys = Set([
            fkIntent.btcb2ClaimPubkeyHex,
            fkIntent.btcb2RefundPubkeyHex,
            fkIntent.btcClaimPubkeyHex,
            fkIntent.btcRefundPubkeyHex
        ])
        guard fourPubkeys.count == 4 else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Supplemental four-key vector must have 4 strictly distinct pubkeys")
        }

        let fkDerived = try strictObjectMap(try requireField(fourKeyObj, "derived"), context: "four_key_vector.derived")
        let fkLen = try strictInt(fkDerived, "canonical_serialized_bytes_len")
        let fkBytesHex = try strictString(fkDerived, "canonical_serialized_bytes_hex")
        let fkDigest = try strictString(fkDerived, "canonical_intent_digest_hex")
        let fkPreviewDigest = try strictString(fkDerived, "preview_intent_json_sha256_hex")
        let fkB2Leg = try strictObjectMap(try requireField(fkDerived, "btcb2_leg"), context: "four_key_vector.derived.btcb2_leg")
        let fkBtcLeg = try strictObjectMap(try requireField(fkDerived, "btc_leg"), context: "four_key_vector.derived.btc_leg")
        let fkPrehashes = try strictObjectMap(try requireField(fkDerived, "role_authorization_prehashes"), context: "four_key_vector.derived.role_authorization_prehashes")
        guard try strictBool(fkPrehashes, "signatures_included") == false else {
            throw SettlementPreflightError.invalidScopeFlag("four_key_vector signatures_included must be false")
        }
        guard Int(fkLen) == expectedFourKeySerializedBytesLen,
              fkDigest == expectedFourKeyCanonicalDigestHex.lowercased() else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Four-key canonical bytes len or digest mismatch")
        }

        let report = try verifyUnsignedBTCB2SettlementPlan(
            intent: fkIntent,
            btcb2ForkAnchor: b2Anchor,
            btcForkAnchor: btcAnchor,
            participantRole: expectedRole,
            claimedCanonicalDigestHex: expectedFourKeyCanonicalDigestHex.lowercased(),
            previewIntentSHA256Hex: fkPreviewDigest
        )

        guard report.canonicalSerializedBytesLen == expectedFourKeySerializedBytesLen,
              report.canonicalSerializedBytesHex == fkBytesHex.lowercased() else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Four-key full 1079-byte preimage mismatch")
        }
        guard try strictString(fkB2Leg, "witness_script_hex") == report.btcb2WitnessScriptHex,
              try strictString(fkB2Leg, "p2wsh_script_pubkey_hex") == report.btcb2P2WSHScriptPubKeyHex,
              try strictString(fkB2Leg, "p2wsh_address_bcrt") == report.btcb2P2WSHRegtestAddress else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Four-key BTCB2 leg mismatch")
        }
        guard try strictString(fkBtcLeg, "witness_script_hex") == report.btcWitnessScriptHex,
              try strictString(fkBtcLeg, "p2wsh_script_pubkey_hex") == report.btcP2WSHScriptPubKeyHex,
              try strictString(fkBtcLeg, "p2wsh_address_bcrt") == report.btcP2WSHRegtestAddress else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Four-key BTC leg mismatch")
        }
        guard try strictString(fkPrehashes, "maker_prehash_hex") == report.makerAuthPrehashHex,
              try strictString(fkPrehashes, "taker_prehash_hex") == report.takerAuthPrehashHex,
              try strictString(fkPrehashes, "maker_verifying_pubkey_hex") == report.makerAuthPubkeyHex,
              try strictString(fkPrehashes, "taker_verifying_pubkey_hex") == report.takerAuthPubkeyHex else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Four-key role prehash or verifying pubkey mismatch")
        }
        return (goldenBytesHex, report)
    }

    // MARK: - Strict AST Decoding Helpers (Zero JSONSerialization Numeric-Bool Coercion)

    private static let allowedIntentKeys: Set<String> = Set(CanonicalIntentProjectionV1.CodingKeys.allCases.map(\.rawValue))
    private static let allowedQtyKeys: Set<String> = Set(TradePreviewQuantityV1.CodingKeys.allCases.map(\.rawValue))

    private static func strictObjectMap(_ val: TradePreviewCanonicalJSON.Value, context: String) throws -> [String: TradePreviewCanonicalJSON.Value] {
        guard case .object(let members) = val else {
            throw SettlementPreflightError.fixtureConformanceMismatch("\(context) must be a JSON object")
        }
        var map: [String: TradePreviewCanonicalJSON.Value] = [:]
        for m in members { map[m.key] = m.value }
        return map
    }

    private static func requireField(_ map: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> TradePreviewCanonicalJSON.Value {
        guard let v = map[key] else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Missing required key '\(key)'")
        }
        return v
    }

    private static func strictString(_ map: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> String {
        guard case .string(let s) = try requireField(map, key) else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Key '\(key)' must be a JSON string")
        }
        return s
    }

    private static func strictBool(_ map: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> Bool {
        guard case .bool(let b) = try requireField(map, key) else {
            throw SettlementPreflightError.invalidScopeFlag("Key '\(key)' must be a strict JSON boolean (numeric coercion forbidden)")
        }
        return b
    }

    private static func strictInt(_ map: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> Int64 {
        guard case .integer(let n) = try requireField(map, key) else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Key '\(key)' must be a safe JSON integer")
        }
        return n
    }

    private static func decodeStrictIntent(fromAST intentAST: TradePreviewCanonicalJSON.Value) throws -> CanonicalIntentProjectionV1 {
        let intentMap = try TradePreviewCanonicalJSON.validateExactObjectKeys(intentAST, allowedKeys: allowedIntentKeys, context: "intent")
        guard let qtyAST = intentMap["qty"] else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Missing 'qty' inside intent")
        }
        _ = try TradePreviewCanonicalJSON.validateExactObjectKeys(qtyAST, allowedKeys: allowedQtyKeys, context: "intent.qty")
        let canonical = TradePreviewCanonicalJSON.canonicalJSONString(for: intentAST)
        return try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: Data(canonical.utf8))
    }

    // MARK: - Binary & Bech32 Helpers

    private static func appendU32BE(_ buf: inout Data, _ v: UInt32) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { buf.append(contentsOf: $0) }
    }

    private static func appendU64BE(_ buf: inout Data, _ v: UInt64) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { buf.append(contentsOf: $0) }
    }

    private static func appendU128BE(_ buf: inout Data, _ low: UInt64) {
        appendU64BE(&buf, 0)
        appendU64BE(&buf, low)
    }

    private static func appendLP(_ buf: inout Data, _ bytes: Data) {
        appendU32BE(&buf, UInt32(bytes.count))
        buf.append(bytes)
    }

    private static func dataToHex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func hexToData(_ hex: String) throws -> Data {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { throw SettlementPreflightError.invalidHex("odd hex length") }
        var out = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else {
                throw SettlementPreflightError.invalidHex("invalid hex byte")
            }
            out.append(b)
            idx = next
        }
        return out
    }

    private static func encodeSegWitV0Bech32(hrp: String, program: [UInt8]) throws -> String {
        let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        let generator: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]

        func polymod(_ values: [UInt8]) -> UInt32 {
            var ch: UInt32 = 1
            for v in values {
                let b = ch >> 25
                ch = ((ch & 0x1ffffff) << 5) ^ UInt32(v)
                for i in 0..<5 where ((b >> i) & 1) != 0 {
                    ch ^= generator[i]
                }
            }
            return ch
        }

        // Convert 8-bit witness program to 5-bit groups with padding
        var acc = 0
        var bits = 0
        var data5: [UInt8] = [0] // witness version 0
        for byte in program {
            acc = (acc << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                data5.append(UInt8((acc >> bits) & 31))
            }
        }
        if bits > 0 {
            data5.append(UInt8((acc << (5 - bits)) & 31))
        }

        var hrpExpanded: [UInt8] = hrp.utf8.map { UInt8($0 >> 5) }
        hrpExpanded.append(0)
        hrpExpanded.append(contentsOf: hrp.utf8.map { UInt8($0 & 31) })

        let mod = polymod(hrpExpanded + data5 + [0, 0, 0, 0, 0, 0]) ^ 1
        var checksum: [UInt8] = []
        for i in 0..<6 {
            checksum.append(UInt8((mod >> (5 * (5 - i))) & 31))
        }
        let encoded = (data5 + checksum).map { charset[Int($0)] }
        return "\(hrp)1\(String(encoded))"
    }
}
