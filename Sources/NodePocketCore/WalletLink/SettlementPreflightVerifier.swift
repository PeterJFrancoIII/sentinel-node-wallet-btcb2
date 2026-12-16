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
    /// Explicit fail-closed disclosure: NodePocketCore has no audited secp256k1 dependency (CryptoKit lacks secp256k1).
    /// Compressed 33-byte prefix/length is checked structurally; full on-curve point validation requires an audited libsecp256k1 dependency or local Knots RPC.
    public let secp256k1CurvePointValidationAvailable: Bool = false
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
        guard claimPK.count == 33 && (claimPK[0] == 0x02 || claimPK[0] == 0x03) else {
            throw SettlementPreflightError.invalidPubkey("claim_pubkey must be 33-byte compressed secp256k1 pubkey")
        }
        guard refundPK.count == 33 && (refundPK[0] == 0x02 || refundPK[0] == 0x03) else {
            throw SettlementPreflightError.invalidPubkey("refund_pubkey must be 33-byte compressed secp256k1 pubkey")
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

    /// Reproduces exact binary length-prefixed SHA-256 digest matching `htlc_contract.rs::canonical_digest_hex`.
    public static func canonicalIntentDigestHex(
        intent: CanonicalIntentProjectionV1,
        btcb2ForkAnchor: String,
        btcForkAnchor: String
    ) throws -> String {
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

        var buf = Data(capacity: 1024)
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
        return dataToHex(Data(SHA256.hash(data: buf)))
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
        if let claimed = claimedCanonicalDigestHex, let previewDigest = previewIntentSHA256Hex,
           claimed.lowercased() == previewDigest.lowercased() {
            throw SettlementPreflightError.previewDigestSubstitutionForbidden
        }
        let computedDigest = try canonicalIntentDigestHex(
            intent: intent,
            btcb2ForkAnchor: btcb2ForkAnchor,
            btcForkAnchor: btcForkAnchor
        )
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

    /// Strict offline conformance entrypoint (`INT-04ARW` W1).
    /// Requires mandatory trusted `expectedFixtureSHA256Hex`, `expectedBTCB2ForkAnchor`, `expectedBTCForkAnchor`,
    /// `expectedRole`, and `expectedCanonicalDigestHex` (never accepts an optional or unpinned digest).
    /// Verifies raw artifact SHA-256, strict recursive JSON (no duplicate keys, no floats, safe integers),
    /// mandatory non-spending scope flags, and exact byte-for-byte agreement on digest, both role prehashes,
    /// both 13-op witnessScripts, both P2WSH SPKs/addresses, and role pubkey mappings.
    public static func verifyConformanceFixture(
        rawFixtureData: Data,
        expectedFixtureSHA256Hex: String,
        expectedBTCB2ForkAnchor: String,
        expectedBTCForkAnchor: String,
        expectedRole: TradePreviewParticipantRole,
        expectedCanonicalDigestHex: String
    ) throws -> OfflineBTCB2SettlementPlanReport {
        let actualSHA = dataToHex(Data(SHA256.hash(data: rawFixtureData)))
        guard actualSHA == expectedFixtureSHA256Hex.lowercased() else {
            throw SettlementPreflightError.fixtureHashMismatch(expected: expectedFixtureSHA256Hex.lowercased(), actual: actualSHA)
        }
        // Strict recursive raw-bytes parse (rejects nested duplicate keys, floats, and >2^53-1 integers)
        _ = try TradePreviewCanonicalJSON.parseStrict(from: rawFixtureData)

        guard let root = try JSONSerialization.jsonObject(with: rawFixtureData, options: []) as? [String: Any] else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Fixture root must be a JSON object")
        }
        guard (root["scope"] as? String) == "OFFLINE_NONSPENDING_PREFLIGHT_ONLY",
              (root["unsigned_only"] as? Bool) == true,
              (root["authoritative"] as? Bool) == false,
              (root["proof_profile_ratified"] as? Bool) == false,
              (root["trading_enabled"] as? Bool) == false,
              (root["contains_secrets_or_private_keys"] as? Bool) == false,
              (root["network"] as? String) == "regtest",
              (root["expected_bech32_hrp"] as? String) == "bcrt" else {
            throw SettlementPreflightError.invalidScopeFlag("Mandatory offline non-spending scope/authority flags failed")
        }
        guard let anchors = root["fork_anchors"] as? [String: Any],
              let b2Anchor = anchors["btcb2_fork_anchor_hash"] as? String,
              let btcAnchor = anchors["btc_fork_anchor_hash"] as? String,
              b2Anchor == expectedBTCB2ForkAnchor.lowercased(),
              btcAnchor == expectedBTCForkAnchor.lowercased() else {
            throw SettlementPreflightError.invalidAnchor("Fixture fork_anchors do not match trusted expected anchors")
        }
        guard let intentObj = root["intent"] else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Missing 'intent' object")
        }
        let intentData = try JSONSerialization.data(withJSONObject: intentObj, options: [])
        let intent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: intentData)

        guard let derived = root["derived"] as? [String: Any],
              let fixtureDigest = derived["canonical_intent_digest_hex"] as? String,
              let previewDigest = derived["preview_intent_json_sha256_hex"] as? String,
              let b2Leg = derived["btcb2_leg"] as? [String: Any],
              let btcLeg = derived["btc_leg"] as? [String: Any],
              let prehashes = derived["role_authorization_prehashes"] as? [String: Any],
              (prehashes["signatures_included"] as? Bool) == false else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Missing or invalid 'derived' section in fixture")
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

        // Exact byte-for-byte assertions against every derived value in Exchange's authoritative fixture
        guard (b2Leg["witness_script_hex"] as? String) == report.btcb2WitnessScriptHex,
              (b2Leg["p2wsh_script_pubkey_hex"] as? String) == report.btcb2P2WSHScriptPubKeyHex,
              (b2Leg["p2wsh_address_bcrt"] as? String) == report.btcb2P2WSHRegtestAddress else {
            throw SettlementPreflightError.fixtureConformanceMismatch("BTCB2 leg derived script/SPK/address mismatch")
        }
        guard (btcLeg["witness_script_hex"] as? String) == report.btcWitnessScriptHex,
              (btcLeg["p2wsh_script_pubkey_hex"] as? String) == report.btcP2WSHScriptPubKeyHex,
              (btcLeg["p2wsh_address_bcrt"] as? String) == report.btcP2WSHRegtestAddress else {
            throw SettlementPreflightError.fixtureConformanceMismatch("BTC leg derived script/SPK/address mismatch")
        }
        guard (prehashes["maker_prehash_hex"] as? String) == report.makerAuthPrehashHex,
              (prehashes["taker_prehash_hex"] as? String) == report.takerAuthPrehashHex,
              (prehashes["maker_verifying_pubkey_hex"] as? String) == report.makerAuthPubkeyHex,
              (prehashes["taker_verifying_pubkey_hex"] as? String) == report.takerAuthPubkeyHex else {
            throw SettlementPreflightError.fixtureConformanceMismatch("Role prehash or verifying pubkey mapping mismatch")
        }
        return report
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
