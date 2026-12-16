import Foundation
import CryptoKit

/// Constants for non-authoritative, read-only `INT-03` / `INT-03R` synthetic regtest trade-intent preview.
/// Never authorizes order entry, balance reservation, signing, HTLC funding/claim/refund, or broadcast.
public enum TradePreviewConstants {
    public static let protocolId = WalletLinkConstants.protocolId
    public static let operationTradePreview = "trade.preview"
    public static let modeRegtestFixtureOnly = "REGTEST_FIXTURE_ONLY"
    public static let supportedNetwork = "regtest"
    public static let maxSafeInteger: Int64 = WalletLinkConstants.maxSafeIntegerMs // 2^53 - 1
    public static let fixedBTCLegDisclosure = "BTC leg requires an independent supported BTC wallet; Knots Wallet controls BTCB2 only and BTC verification is unavailable unless independently evidenced."

    // Candidate B Grid & Policy V1 constants (mirrored from Exchange CanonicalHtlcSwapIntent)
    public static let supportedMarketId = "BTCB2-BTC"
    public static let supportedPolicyVersion = "SENTINEL_HTLC_INTENT_POLICY_V1"
    public static let baseLotAtomic: Int64 = 10_000_000
    public static let quoteQuantumAtomic: Int64 = 1
    public static let dustFloorP2WSHSats: Int64 = 330
    public static let minRecoveryReserveSats: Int64 = 1_000
    public static let minCrossChainDeadlineMarginSecs: Int64 = 1_800
    public static let defaultMaxCacheEntries: Int = 256
}

public enum TradePreviewParticipantRole: String, Codable, Sendable, Equatable {
    case maker = "maker"
    case taker = "taker"
}

public enum TradePreviewError: Error, LocalizedError, Sendable, Equatable {
    case malformedJSON(String)
    case duplicateJSONKey(String)
    case unknownJSONKey(String)
    case floatingPointForbidden(String)
    case integerOverflow(String)
    case invalidEnvelopeField(String)
    case authoritativePreviewForbidden
    case btcLegDisclosureMismatch
    case sameChainAnchorForbidden
    case chainInstanceMismatch(leg: String, expected: String, actual: String)
    case originMismatch(expected: String, actual: String)
    case accountMismatch(expected: String, actual: String)
    case pairingMismatch(expected: String, actual: String)
    case roleMismatch(expected: String, actual: String)
    case expired
    case digestMismatch(expected: String, computed: String)
    case economicPolicyViolation(String)
    case requestIdMismatch(expected: String, actual: String)
    case idempotencyConflict(requestId: String)
    case expiredRequestIdReuseForbidden(requestId: String)
    case cacheCapacityExceeded(maxEntries: Int)

    public var errorDescription: String? {
        switch self {
        case .malformedJSON(let m): return "Malformed trade-preview JSON: \(m)"
        case .duplicateJSONKey(let k): return "Duplicate JSON key rejected: \(k)"
        case .unknownJSONKey(let k): return "Unknown JSON key rejected: \(k)"
        case .floatingPointForbidden(let n): return "Floating-point number forbidden in trade preview: \(n)"
        case .integerOverflow(let n): return "Integer out of safe range [0, 2^53-1]: \(n)"
        case .invalidEnvelopeField(let m): return "Invalid trade-preview envelope field: \(m)"
        case .authoritativePreviewForbidden: return "trade.preview MUST be non-authoritative (authoritative=false)."
        case .btcLegDisclosureMismatch: return "btc_leg_disclosure must match exact fixed disclosure literal."
        case .sameChainAnchorForbidden: return "BTCB2 and BTC legs must have distinct non-genesis chain_instance_id anchors."
        case .chainInstanceMismatch(let leg, let exp, let act): return "\(leg) chain_instance_id mismatch: expected \(exp), got \(act)"
        case .originMismatch(let exp, let act): return "Origin mismatch: expected \(exp), got \(act)"
        case .accountMismatch(let exp, let act): return "Account mismatch: expected \(exp), got \(act)"
        case .pairingMismatch(let exp, let act): return "Pairing mismatch: expected \(exp), got \(act)"
        case .roleMismatch(let exp, let act): return "Participant role mismatch: expected \(exp), got \(act)"
        case .expired: return "Trade preview has expired."
        case .digestMismatch(let exp, let comp): return "Canonical intent_sha256 mismatch: expected \(exp), computed \(comp)"
        case .economicPolicyViolation(let m): return "Canonical HTLC intent economic/policy violation: \(m)"
        case .requestIdMismatch(let exp, let act): return "Response request_id mismatch: expected \(exp), got \(act)"
        case .idempotencyConflict(let id): return "Conflicting trade-preview envelope for existing request_id: \(id)"
        case .expiredRequestIdReuseForbidden(let id): return "Expired trade-preview request_id cannot be resurrected within pairing lifetime: \(id)"
        case .cacheCapacityExceeded(let max): return "Trade-preview idempotency cache capacity (\(max)) exceeded; failing closed without evicting active identities."
        }
    }
}

/// Strict recursive RFC 8785 canonical JSON parser, serializer, and SHA-256 digest engine.
/// Operates directly on original raw UTF-8 bytes to guarantee:
/// - Duplicate object keys at ANY nesting depth fail closed.
/// - Floating-point numbers (`.`, `e`, `E`) fail closed.
/// - Negative integers or integers > 2^53 - 1 fail closed.
/// - Object keys at every depth are sorted by UTF-16 code units (RFC 8785 §3.2.3).
public enum TradePreviewCanonicalJSON {
    public struct Member: Sendable, Equatable {
        public let key: String
        public let value: Value
        public init(key: String, value: Value) {
            self.key = key
            self.value = value
        }
    }

    public indirect enum Value: Sendable, Equatable {
        case object([Member])
        case array([Value])
        case string(String)
        case integer(Int64)
        case bool(Bool)
        case null
    }

    public static func parseStrict(from data: Data) throws -> Value {
        guard let text = String(data: data, encoding: .utf8) else {
            throw TradePreviewError.malformedJSON("Payload is not valid UTF-8")
        }
        return try parseStrict(from: text)
    }

    public static func parseStrict(from json: String) throws -> Value {
        let chars = Array(json.unicodeScalars)
        var i = 0
        var depth = 0

        func skipWS() {
            while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" || chars[i] == "\r") {
                i += 1
            }
        }

        func parseString() throws -> String {
            guard i < chars.count, chars[i] == "\"" else {
                throw TradePreviewError.malformedJSON("Expected '\"'")
            }
            i += 1
            var out = ""
            while i < chars.count {
                let c = chars[i]
                i += 1
                if c == "\"" { return out }
                if c == "\\" {
                    guard i < chars.count else { throw TradePreviewError.malformedJSON("Unterminated escape") }
                    let esc = chars[i]
                    i += 1
                    switch esc {
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    case "/": out.append("/")
                    case "b": out.append("\u{08}")
                    case "f": out.append("\u{0C}")
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "u":
                        guard i + 4 <= chars.count else { throw TradePreviewError.malformedJSON("Invalid unicode escape") }
                        let hex = String(String.UnicodeScalarView(chars[i..<(i + 4)]))
                        guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else {
                            throw TradePreviewError.malformedJSON("Invalid unicode scalar escape")
                        }
                        out.unicodeScalars.append(scalar)
                        i += 4
                    default:
                        throw TradePreviewError.malformedJSON("Invalid escape character")
                    }
                } else if c.value < 0x20 {
                    throw TradePreviewError.malformedJSON("Unescaped control character in string")
                } else {
                    out.unicodeScalars.append(c)
                }
            }
            throw TradePreviewError.malformedJSON("Unterminated string")
        }

        func parseValue() throws -> Value {
            skipWS()
            guard i < chars.count else { throw TradePreviewError.malformedJSON("Unexpected end of JSON") }
            guard depth <= 32 else { throw TradePreviewError.malformedJSON("JSON nesting too deep") }

            switch chars[i] {
            case "{":
                depth += 1
                defer { depth -= 1 }
                i += 1
                skipWS()
                var pairs: [Member] = []
                var seen = Set<String>()
                if i < chars.count && chars[i] == "}" {
                    i += 1
                    return .object(pairs)
                }
                while true {
                    skipWS()
                    let key = try parseString()
                    if !seen.insert(key).inserted {
                        throw TradePreviewError.duplicateJSONKey(key)
                    }
                    skipWS()
                    guard i < chars.count && chars[i] == ":" else {
                        throw TradePreviewError.malformedJSON("Expected ':' after key '\(key)'")
                    }
                    i += 1
                    let val = try parseValue()
                    pairs.append(Member(key: key, value: val))
                    skipWS()
                    guard i < chars.count else { throw TradePreviewError.malformedJSON("Unterminated object") }
                    if chars[i] == "}" { i += 1; return .object(pairs) }
                    guard chars[i] == "," else { throw TradePreviewError.malformedJSON("Expected ',' or '}'") }
                    i += 1
                }
            case "[":
                depth += 1
                defer { depth -= 1 }
                i += 1
                skipWS()
                var items: [Value] = []
                if i < chars.count && chars[i] == "]" {
                    i += 1
                    return .array(items)
                }
                while true {
                    items.append(try parseValue())
                    skipWS()
                    guard i < chars.count else { throw TradePreviewError.malformedJSON("Unterminated array") }
                    if chars[i] == "]" { i += 1; return .array(items) }
                    guard chars[i] == "," else { throw TradePreviewError.malformedJSON("Expected ',' or ']'") }
                    i += 1
                }
            case "\"":
                return .string(try parseString())
            case "t":
                guard i + 4 <= chars.count, String(String.UnicodeScalarView(chars[i..<(i + 4)])) == "true" else {
                    throw TradePreviewError.malformedJSON("Invalid literal")
                }
                i += 4
                return .bool(true)
            case "f":
                guard i + 5 <= chars.count, String(String.UnicodeScalarView(chars[i..<(i + 5)])) == "false" else {
                    throw TradePreviewError.malformedJSON("Invalid literal")
                }
                i += 5
                return .bool(false)
            case "n":
                guard i + 4 <= chars.count, String(String.UnicodeScalarView(chars[i..<(i + 4)])) == "null" else {
                    throw TradePreviewError.malformedJSON("Invalid literal")
                }
                i += 4
                return .null
            default:
                let start = i
                while i < chars.count && chars[i] != "," && chars[i] != "}" && chars[i] != "]" && chars[i] != " " && chars[i] != "\n" && chars[i] != "\r" && chars[i] != "\t" {
                    i += 1
                }
                let token = String(String.UnicodeScalarView(chars[start..<i]))
                guard !token.isEmpty else { throw TradePreviewError.malformedJSON("Empty token") }
                if token.contains(".") || token.contains("e") || token.contains("E") {
                    throw TradePreviewError.floatingPointForbidden(token)
                }
                if token.hasPrefix("-") {
                    throw TradePreviewError.integerOverflow(token)
                }
                if token.count > 1 && token.hasPrefix("0") {
                    throw TradePreviewError.malformedJSON("Leading zero forbidden in integer: \(token)")
                }
                guard token.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                      let parsed = Int64(token),
                      parsed >= 0 && parsed <= TradePreviewConstants.maxSafeInteger else {
                    throw TradePreviewError.integerOverflow(token)
                }
                return .integer(parsed)
            }
        }

        let root = try parseValue()
        skipWS()
        guard i == chars.count else {
            throw TradePreviewError.malformedJSON("Trailing bytes after JSON")
        }
        return root
    }

    public static func canonicalJSONString(for value: Value) -> String {
        switch value {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .integer(let n): return "\(n)"
        case .string(let s): return jsonEscapeString(s)
        case .array(let items):
            return "[\(items.map(canonicalJSONString(for:)).joined(separator: ","))]"
        case .object(let pairs):
            let sorted = pairs.sorted { lhs, rhs in
                lhs.key.utf16.lexicographicallyPrecedes(rhs.key.utf16)
            }
            let rendered = sorted.map { "\(jsonEscapeString($0.key)):\(canonicalJSONString(for: $0.value))" }
            return "{\(rendered.joined(separator: ","))}"
        }
    }

    public static func sha256Hex(ofCanonicalString canonical: String) -> String {
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func canonicalizeAndDigest(rawJSON: Data) throws -> (canonicalJSON: String, sha256Hex: String) {
        let parsed = try parseStrict(from: rawJSON)
        let canonical = canonicalJSONString(for: parsed)
        return (canonical, sha256Hex(ofCanonicalString: canonical))
    }

    internal static func validateExactObjectKeys(_ value: Value, allowedKeys: Set<String>, context: String) throws -> [String: Value] {
        guard case .object(let members) = value else {
            throw TradePreviewError.malformedJSON("\(context) must be a JSON object")
        }
        var map: [String: Value] = [:]
        for m in members {
            if !allowedKeys.contains(m.key) {
                throw TradePreviewError.unknownJSONKey(m.key)
            }
            map[m.key] = m.value
        }
        for req in allowedKeys where map[req] == nil {
            throw TradePreviewError.malformedJSON("Missing required key '\(req)' in \(context)")
        }
        return map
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
}

// MARK: - Authoritative INT-03R Typed Projections (Matching Exchange `trade_preview_v1.rs` & Golden Fixture)

public struct TradePreviewQuantityV1: Codable, Sendable, Equatable {
    public let baseAtomic: Int64
    public let priceTicks: Int64
    public let qtyLots: Int64
    public let quoteAtomic: Int64

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case baseAtomic = "base_atomic"
        case priceTicks = "price_ticks"
        case qtyLots = "qty_lots"
        case quoteAtomic = "quote_atomic"
    }

    public init(baseAtomic: Int64, priceTicks: Int64, qtyLots: Int64, quoteAtomic: Int64) {
        self.baseAtomic = baseAtomic
        self.priceTicks = priceTicks
        self.qtyLots = qtyLots
        self.quoteAtomic = quoteAtomic
    }

    public func validateCandidateBGrid() throws {
        guard qtyLots > 0, priceTicks > 0 else {
            throw TradePreviewError.economicPolicyViolation("qty_lots and price_ticks must be > 0")
        }
        let (expectedBase, baseOverflow) = qtyLots.multipliedReportingOverflow(by: TradePreviewConstants.baseLotAtomic)
        guard !baseOverflow, expectedBase <= TradePreviewConstants.maxSafeInteger, expectedBase == baseAtomic else {
            throw TradePreviewError.economicPolicyViolation("base_atomic (\(baseAtomic)) must equal qty_lots * \(TradePreviewConstants.baseLotAtomic)")
        }
        let (lotsTimesTicks, quoteOverflow1) = qtyLots.multipliedReportingOverflow(by: priceTicks)
        let (expectedQuote, quoteOverflow2) = lotsTimesTicks.multipliedReportingOverflow(by: TradePreviewConstants.quoteQuantumAtomic)
        guard !quoteOverflow1, !quoteOverflow2, expectedQuote <= TradePreviewConstants.maxSafeInteger, expectedQuote == quoteAtomic else {
            throw TradePreviewError.economicPolicyViolation("quote_atomic (\(quoteAtomic)) must equal qty_lots * price_ticks * \(TradePreviewConstants.quoteQuantumAtomic)")
        }
        guard baseAtomic >= TradePreviewConstants.dustFloorP2WSHSats,
              quoteAtomic >= TradePreviewConstants.dustFloorP2WSHSats else {
            throw TradePreviewError.economicPolicyViolation("Amounts must be >= P2WSH dust floor (\(TradePreviewConstants.dustFloorP2WSHSats) sats)")
        }
    }
}

public struct CanonicalIntentProjectionV1: Codable, Sendable, Equatable {
    public let authorizedBtcFunderSpks: [String]
    public let authorizedBtcb2FunderSpks: [String]
    public let btcClaimDestAddr: String
    public let btcClaimPubkeyHex: String
    public let btcExpectedDeadlineUnixS: Int64
    public let btcMaxFeeCumulativeSats: Int64
    public let btcMaxFeePerPhaseSats: Int64
    public let btcRecoveryReserveSats: Int64
    public let btcRefundDestAddr: String
    public let btcRefundLocktimeBlocks: Int64
    public let btcRefundPubkeyHex: String
    public let btcb2ClaimDestAddr: String
    public let btcb2ClaimPubkeyHex: String
    public let btcb2ExpectedDeadlineUnixS: Int64
    public let btcb2MaxFeeCumulativeSats: Int64
    public let btcb2MaxFeePerPhaseSats: Int64
    public let btcb2RecoveryReserveSats: Int64
    public let btcb2RefundDestAddr: String
    public let btcb2RefundLocktimeBlocks: Int64
    public let btcb2RefundPubkeyHex: String
    public let hashlockHex: String
    public let makerId: String
    public let marketId: String
    public let policyVersion: String
    public let qty: TradePreviewQuantityV1
    public let settlementId: String
    public let takerId: String

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case authorizedBtcFunderSpks = "authorized_btc_funder_spks"
        case authorizedBtcb2FunderSpks = "authorized_btcb2_funder_spks"
        case btcClaimDestAddr = "btc_claim_dest_addr"
        case btcClaimPubkeyHex = "btc_claim_pubkey_hex"
        case btcExpectedDeadlineUnixS = "btc_expected_deadline_unix_s"
        case btcMaxFeeCumulativeSats = "btc_max_fee_cumulative_sats"
        case btcMaxFeePerPhaseSats = "btc_max_fee_per_phase_sats"
        case btcRecoveryReserveSats = "btc_recovery_reserve_sats"
        case btcRefundDestAddr = "btc_refund_dest_addr"
        case btcRefundLocktimeBlocks = "btc_refund_locktime_blocks"
        case btcRefundPubkeyHex = "btc_refund_pubkey_hex"
        case btcb2ClaimDestAddr = "btcb2_claim_dest_addr"
        case btcb2ClaimPubkeyHex = "btcb2_claim_pubkey_hex"
        case btcb2ExpectedDeadlineUnixS = "btcb2_expected_deadline_unix_s"
        case btcb2MaxFeeCumulativeSats = "btcb2_max_fee_cumulative_sats"
        case btcb2MaxFeePerPhaseSats = "btcb2_max_fee_per_phase_sats"
        case btcb2RecoveryReserveSats = "btcb2_recovery_reserve_sats"
        case btcb2RefundDestAddr = "btcb2_refund_dest_addr"
        case btcb2RefundLocktimeBlocks = "btcb2_refund_locktime_blocks"
        case btcb2RefundPubkeyHex = "btcb2_refund_pubkey_hex"
        case hashlockHex = "hashlock_hex"
        case makerId = "maker_id"
        case marketId = "market_id"
        case policyVersion = "policy_version"
        case qty = "qty"
        case settlementId = "settlement_id"
        case takerId = "taker_id"
    }

    public func validateEconomicPolicy() throws {
        guard marketId == TradePreviewConstants.supportedMarketId else {
            throw TradePreviewError.economicPolicyViolation("Unsupported market_id: \(marketId)")
        }
        guard policyVersion == TradePreviewConstants.supportedPolicyVersion else {
            throw TradePreviewError.economicPolicyViolation("Unsupported policy_version: \(policyVersion)")
        }
        guard !settlementId.isEmpty, !makerId.isEmpty, !takerId.isEmpty else {
            throw TradePreviewError.economicPolicyViolation("settlement_id, maker_id, and taker_id must be non-empty")
        }
        guard makerId != takerId else {
            throw TradePreviewError.economicPolicyViolation("maker_id and taker_id must be distinct")
        }
        try qty.validateCandidateBGrid()

        // Fee caps & recovery reserves
        guard btcb2MaxFeePerPhaseSats > 0, btcb2MaxFeePerPhaseSats <= btcb2MaxFeeCumulativeSats,
              btcMaxFeePerPhaseSats > 0, btcMaxFeePerPhaseSats <= btcMaxFeeCumulativeSats else {
            throw TradePreviewError.economicPolicyViolation("Per-phase fee cap must be > 0 and <= cumulative fee cap on both legs")
        }
        guard btcb2RecoveryReserveSats >= TradePreviewConstants.minRecoveryReserveSats,
              btcRecoveryReserveSats >= TradePreviewConstants.minRecoveryReserveSats else {
            throw TradePreviewError.economicPolicyViolation("Recovery reserve must be >= \(TradePreviewConstants.minRecoveryReserveSats) sats on both legs")
        }

        // Cross-chain deadline & locktime ordering
        guard btcExpectedDeadlineUnixS > 0, btcb2ExpectedDeadlineUnixS > 0 else {
            throw TradePreviewError.economicPolicyViolation("Expected deadlines must be > 0")
        }
        let (minBtcb2Deadline, deadlineOverflow) = btcExpectedDeadlineUnixS.addingReportingOverflow(TradePreviewConstants.minCrossChainDeadlineMarginSecs)
        guard !deadlineOverflow, btcb2ExpectedDeadlineUnixS >= minBtcb2Deadline else {
            throw TradePreviewError.economicPolicyViolation("BTCB2 deadline must exceed BTC deadline by >= \(TradePreviewConstants.minCrossChainDeadlineMarginSecs)s")
        }
        guard btcb2RefundLocktimeBlocks >= 1, btcb2RefundLocktimeBlocks < 500_000_000,
              btcRefundLocktimeBlocks >= 1, btcRefundLocktimeBlocks < 500_000_000 else {
            throw TradePreviewError.economicPolicyViolation("Refund block locktimes must each be in 1..<500_000_000 (cross-chain absolute heights are not directly comparable)")
        }

        // Cryptographic field shapes
        guard Self.isLowercaseHex(hashlockHex, length: 64), hashlockHex != String(repeating: "0", count: 64) else {
            throw TradePreviewError.economicPolicyViolation("hashlock_hex must be a non-zero 64-char lowercase hex SHA-256 hash")
        }
        for (name, pk) in [
            ("btcb2_claim_pubkey_hex", btcb2ClaimPubkeyHex),
            ("btcb2_refund_pubkey_hex", btcb2RefundPubkeyHex),
            ("btc_claim_pubkey_hex", btcClaimPubkeyHex),
            ("btc_refund_pubkey_hex", btcRefundPubkeyHex)
        ] {
            guard Self.isCompressedPubkeyHex(pk) else {
                throw TradePreviewError.economicPolicyViolation("\(name) must be a 33-byte compressed secp256k1 pubkey hex")
            }
        }
        for (name, addr) in [
            ("btcb2_claim_dest_addr", btcb2ClaimDestAddr),
            ("btcb2_refund_dest_addr", btcb2RefundDestAddr),
            ("btc_claim_dest_addr", btcClaimDestAddr),
            ("btc_refund_dest_addr", btcRefundDestAddr)
        ] {
            guard Self.isRegtestSegwitV0Address(addr) else {
                throw TradePreviewError.economicPolicyViolation("\(name) must be a valid regtest bcrt1q... SegWit v0 address")
            }
        }
        guard !authorizedBtcb2FunderSpks.isEmpty, !authorizedBtcFunderSpks.isEmpty else {
            throw TradePreviewError.economicPolicyViolation("Authorized funder scriptPubKey lists must be non-empty")
        }
        for spk in authorizedBtcb2FunderSpks + authorizedBtcFunderSpks {
            let isP2WPKH = spk.hasPrefix("0014") && Self.isLowercaseHex(spk, length: 44)
            let isP2WSH = spk.hasPrefix("0020") && Self.isLowercaseHex(spk, length: 68)
            guard isP2WPKH || isP2WSH else {
                throw TradePreviewError.economicPolicyViolation("Authorized funder SPK must be SegWit v0 P2WPKH (0014 + 40 hex) or P2WSH (0020 + 64 hex)")
            }
        }
    }

    private static func isLowercaseHex(_ s: String, length: Int) -> Bool {
        guard s.utf8.count == length else { return false }
        return s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    private static func isCompressedPubkeyHex(_ s: String) -> Bool {
        guard isLowercaseHex(s, length: 66) else { return false }
        return s.hasPrefix("02") || s.hasPrefix("03")
    }

    private static func isRegtestSegwitV0Address(_ s: String) -> Bool {
        WalletLinkBech32.validateSegWitV0Address(s, expectedHRP: "bcrt")
    }
}

/// Complete authoritative 16-key `INT-03R` non-authoritative trade-preview envelope.
public struct TradePreviewEnvelopeV1: Codable, Sendable, Equatable {
    public let accountRef: String
    public let authoritative: Bool
    public let btcChainInstanceId: String
    public let btcLegDisclosure: String
    public let btcb2ChainInstanceId: String
    public let expiresAtMs: Int64
    public let intent: CanonicalIntentProjectionV1
    public let intentSHA256: String
    public let mode: String
    public let network: String
    public let operation: String
    public let origin: String
    public let pairingId: String
    public let participantRole: TradePreviewParticipantRole
    public let protocolId: String
    public let requestId: String

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case accountRef = "account_ref"
        case authoritative = "authoritative"
        case btcChainInstanceId = "btc_chain_instance_id"
        case btcLegDisclosure = "btc_leg_disclosure"
        case btcb2ChainInstanceId = "btcb2_chain_instance_id"
        case expiresAtMs = "expires_at_ms"
        case intent = "intent"
        case intentSHA256 = "intent_sha256"
        case mode = "mode"
        case network = "network"
        case operation = "operation"
        case origin = "origin"
        case pairingId = "pairing_id"
        case participantRole = "participant_role"
        case protocolId = "protocol"
        case requestId = "request_id"
    }

    private static let allowedEnvelopeKeys: Set<String> = Set(CodingKeys.allCases.map(\.rawValue))
    private static let allowedIntentKeys: Set<String> = Set(CanonicalIntentProjectionV1.CodingKeys.allCases.map(\.rawValue))
    private static let allowedQtyKeys: Set<String> = Set(TradePreviewQuantityV1.CodingKeys.allCases.map(\.rawValue))

    /// Strict raw-bytes decoder enforcing:
    /// - Zero duplicate keys at ANY nesting depth
    /// - Zero unknown or missing keys in envelope (16 keys), intent (27 keys), and qty (4 keys)
    /// - Zero floating-point numbers and all integers in `[0, 2^53 - 1]`
    /// Returns decoded typed envelope plus exact RFC 8785 canonical JSON & SHA-256 of both `intent` and full `envelope`.
    public static func decodeStrict(
        from rawData: Data
    ) throws -> (envelope: TradePreviewEnvelopeV1, canonicalIntentJSON: String, computedIntentSHA256: String, fullEnvelopeSHA256: String) {
        let ast = try TradePreviewCanonicalJSON.parseStrict(from: rawData)
        let envMap = try TradePreviewCanonicalJSON.validateExactObjectKeys(ast, allowedKeys: allowedEnvelopeKeys, context: "trade.preview envelope")
        guard let intentAST = envMap["intent"] else {
            throw TradePreviewError.malformedJSON("Missing required key 'intent'")
        }
        let intentMap = try TradePreviewCanonicalJSON.validateExactObjectKeys(intentAST, allowedKeys: allowedIntentKeys, context: "intent")
        guard let qtyAST = intentMap["qty"] else {
            throw TradePreviewError.malformedJSON("Missing required key 'qty'")
        }
        _ = try TradePreviewCanonicalJSON.validateExactObjectKeys(qtyAST, allowedKeys: allowedQtyKeys, context: "intent.qty")

        let canonicalIntent = TradePreviewCanonicalJSON.canonicalJSONString(for: intentAST)
        let computedIntentSHA256 = TradePreviewCanonicalJSON.sha256Hex(ofCanonicalString: canonicalIntent)
        let canonicalEnvelope = TradePreviewCanonicalJSON.canonicalJSONString(for: ast)
        let fullEnvelopeSHA256 = TradePreviewCanonicalJSON.sha256Hex(ofCanonicalString: canonicalEnvelope)

        let decoded: TradePreviewEnvelopeV1
        do {
            decoded = try JSONDecoder().decode(TradePreviewEnvelopeV1.self, from: rawData)
        } catch {
            throw TradePreviewError.malformedJSON(error.localizedDescription)
        }
        return (decoded, canonicalIntent, computedIntentSHA256, fullEnvelopeSHA256)
    }

    /// Validates all envelope bindings, fixed disclosure/non-authoritative gates, `now >= expiry`,
    /// distinct non-genesis chain anchors, `intent_sha256` consistency, role/participant match,
    /// and complete Candidate B / Policy V1 economic checks.
    public func validate(
        expectedOrigin: String,
        expectedPairingId: String,
        expectedAccountRef: String,
        expectedRole: TradePreviewParticipantRole,
        expectedBTCB2ChainInstanceId: String,
        expectedBTCChainInstanceId: String? = nil,
        computedIntentSHA256: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws {
        guard protocolId == TradePreviewConstants.protocolId else {
            throw TradePreviewError.invalidEnvelopeField("protocol must equal \(TradePreviewConstants.protocolId)")
        }
        guard operation == TradePreviewConstants.operationTradePreview else {
            throw TradePreviewError.invalidEnvelopeField("operation must equal \(TradePreviewConstants.operationTradePreview)")
        }
        guard mode == TradePreviewConstants.modeRegtestFixtureOnly else {
            throw TradePreviewError.invalidEnvelopeField("mode must equal \(TradePreviewConstants.modeRegtestFixtureOnly)")
        }
        guard !authoritative else {
            throw TradePreviewError.authoritativePreviewForbidden
        }
        guard btcLegDisclosure == TradePreviewConstants.fixedBTCLegDisclosure else {
            throw TradePreviewError.btcLegDisclosureMismatch
        }
        guard network == TradePreviewConstants.supportedNetwork else {
            throw TradePreviewError.invalidEnvelopeField("network must equal \(TradePreviewConstants.supportedNetwork)")
        }
        guard !requestId.isEmpty, requestId.utf8.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else {
            throw TradePreviewError.invalidEnvelopeField("request_id must be non-empty printable ASCII")
        }
        guard expiresAtMs > 0 && expiresAtMs <= TradePreviewConstants.maxSafeInteger else {
            throw TradePreviewError.integerOverflow("\(expiresAtMs)")
        }
        // Strict INT-03R expiry rule: reject now >= expiry!
        guard nowMs < expiresAtMs else {
            throw TradePreviewError.expired
        }
        guard origin == expectedOrigin else {
            throw TradePreviewError.originMismatch(expected: expectedOrigin, actual: origin)
        }
        guard pairingId == expectedPairingId else {
            throw TradePreviewError.pairingMismatch(expected: expectedPairingId, actual: pairingId)
        }
        guard accountRef == expectedAccountRef else {
            throw TradePreviewError.accountMismatch(expected: expectedAccountRef, actual: accountRef)
        }
        guard participantRole == expectedRole else {
            throw TradePreviewError.roleMismatch(expected: expectedRole.rawValue, actual: participantRole.rawValue)
        }
        // Bind participant role to exact maker_id / taker_id inside intent
        switch participantRole {
        case .maker:
            guard accountRef == intent.makerId else {
                throw TradePreviewError.roleMismatch(expected: "maker_id == \(accountRef)", actual: intent.makerId)
            }
        case .taker:
            guard accountRef == intent.takerId else {
                throw TradePreviewError.roleMismatch(expected: "taker_id == \(accountRef)", actual: intent.takerId)
            }
        }
        guard WalletLinkConstants.isValidChainInstanceId(btcb2ChainInstanceId) else {
            throw TradePreviewError.chainInstanceMismatch(leg: "BTCB2", expected: "64-hex non-genesis checkpoint", actual: btcb2ChainInstanceId)
        }
        guard WalletLinkConstants.isValidChainInstanceId(btcChainInstanceId) else {
            throw TradePreviewError.chainInstanceMismatch(leg: "BTC", expected: "64-hex non-genesis checkpoint", actual: btcChainInstanceId)
        }
        guard btcb2ChainInstanceId != btcChainInstanceId else {
            throw TradePreviewError.sameChainAnchorForbidden
        }
        guard btcb2ChainInstanceId == expectedBTCB2ChainInstanceId else {
            throw TradePreviewError.chainInstanceMismatch(leg: "BTCB2", expected: expectedBTCB2ChainInstanceId, actual: btcb2ChainInstanceId)
        }
        if let expectedBTC = expectedBTCChainInstanceId, btcChainInstanceId != expectedBTC {
            throw TradePreviewError.chainInstanceMismatch(leg: "BTC", expected: expectedBTC, actual: btcChainInstanceId)
        }
        guard computedIntentSHA256 == intentSHA256 else {
            throw TradePreviewError.digestMismatch(expected: intentSHA256, computed: computedIntentSHA256)
        }
        // Independent economic & policy verification (catches invalid terms even when intent_sha256 was recomputed!)
        try intent.validateEconomicPolicy()
    }

    /// Internal-only mapping to `TradePreviewDisplayModel`. Callers MUST construct UI display models
    /// exclusively through `ValidatedTradePreview` after full context, digest, economic, expiry, and idempotency validation.
    internal func toDisplayModel() -> TradePreviewDisplayModel {
        TradePreviewDisplayModel(
            requestId: requestId,
            pairingId: pairingId,
            accountRef: accountRef,
            origin: origin,
            participantRole: participantRole,
            btcb2ChainInstanceId: btcb2ChainInstanceId,
            btcChainInstanceId: btcChainInstanceId,
            btcb2AmountSats: intent.qty.baseAtomic,
            btcAmountSats: intent.qty.quoteAtomic,
            btcb2FeeCapSats: intent.btcb2MaxFeeCumulativeSats,
            btcFeeCapSats: intent.btcMaxFeeCumulativeSats,
            btcb2DeadlineLabel: "height \(intent.btcb2RefundLocktimeBlocks) (unix \(intent.btcb2ExpectedDeadlineUnixS))",
            btcDeadlineLabel: "height \(intent.btcRefundLocktimeBlocks) (unix \(intent.btcExpectedDeadlineUnixS))",
            intentSHA256: intentSHA256,
            expiresAtMs: expiresAtMs
        )
    }
}

/// Exact 3-field request for `POST /api/v1/wallet-link/trade-preview` (`INT-03R`).
/// Zero caller-supplied trade terms; wallet bearer credential only.
public struct WalletLinkTradePreviewRequest: Codable, Sendable, Equatable {
    public let protocolId: String
    public let pairingId: String
    public let requestId: String

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case pairingId = "pairing_id"
        case requestId = "request_id"
    }

    public init(
        protocolId: String = TradePreviewConstants.protocolId,
        pairingId: String,
        requestId: String
    ) {
        self.protocolId = protocolId
        self.pairingId = pairingId
        self.requestId = requestId
    }
}

/// Sealed validated-only wrapper (`INT-03JW` W1).
/// Can ONLY be constructed after strict raw-bytes decoding, explicit `request_id` binding,
/// independent trusted session/manifest/role/context validation, canonical digest verification,
/// Candidate B / Policy V1 economic checks, `now < expiry`, and scoped full-envelope idempotency.
/// NOTE: `expectedBTCChainInstanceId` is a manifest reference binding ONLY — never a proof of BTC consensus.
public struct ValidatedTradePreview: Sendable, Equatable {
    public let envelope: TradePreviewEnvelopeV1
    public let canonicalIntentJSON: String
    public let computedIntentSHA256: String
    public let fullEnvelopeSHA256: String
    public let idempotencyOutcome: TradePreviewIdempotencyCache.Outcome
    public let displayModel: TradePreviewDisplayModel

    internal init(
        envelope: TradePreviewEnvelopeV1,
        canonicalIntentJSON: String,
        computedIntentSHA256: String,
        fullEnvelopeSHA256: String,
        idempotencyOutcome: TradePreviewIdempotencyCache.Outcome
    ) {
        self.envelope = envelope
        self.canonicalIntentJSON = canonicalIntentJSON
        self.computedIntentSHA256 = computedIntentSHA256
        self.fullEnvelopeSHA256 = fullEnvelopeSHA256
        self.idempotencyOutcome = idempotencyOutcome
        self.displayModel = envelope.toDisplayModel()
    }

    public static func decodeAndValidate(
        rawData: Data,
        expectedRequestId: String,
        expectedOrigin: String,
        expectedPairingId: String,
        expectedAccountRef: String,
        expectedRole: TradePreviewParticipantRole,
        expectedBTCB2ChainInstanceId: String,
        expectedBTCChainInstanceId: String? = nil,
        idempotencyCache: TradePreviewIdempotencyCache,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws -> ValidatedTradePreview {
        let (envelope, canonicalIntent, computedDigest, fullEnvDigest) = try TradePreviewEnvelopeV1.decodeStrict(from: rawData)
        guard envelope.requestId == expectedRequestId else {
            throw TradePreviewError.requestIdMismatch(expected: expectedRequestId, actual: envelope.requestId)
        }
        try envelope.validate(
            expectedOrigin: expectedOrigin,
            expectedPairingId: expectedPairingId,
            expectedAccountRef: expectedAccountRef,
            expectedRole: expectedRole,
            expectedBTCB2ChainInstanceId: expectedBTCB2ChainInstanceId,
            expectedBTCChainInstanceId: expectedBTCChainInstanceId,
            computedIntentSHA256: computedDigest,
            nowMs: nowMs
        )
        let outcome = try idempotencyCache.recordOrVerify(
            origin: expectedOrigin,
            pairingId: expectedPairingId,
            accountRef: expectedAccountRef,
            requestId: expectedRequestId,
            fullEnvelopeSHA256: fullEnvDigest,
            expiresAtMs: envelope.expiresAtMs,
            nowMs: nowMs
        )
        return ValidatedTradePreview(
            envelope: envelope,
            canonicalIntentJSON: canonicalIntent,
            computedIntentSHA256: computedDigest,
            fullEnvelopeSHA256: fullEnvDigest,
            idempotencyOutcome: outcome
        )
    }
}

/// Scoped full-envelope idempotency cache with fail-closed bounded lifecycle (`INT-03JW` W1).
/// - Keyed by `(origin, pairing_id, account_ref, request_id)` -> `(fullEnvelopeSHA256, expiresAtMs)`.
/// - NEVER evicts unexpired identities when full (fails closed with `.cacheCapacityExceeded`).
/// - NEVER resurrects an expired `request_id` within the same pairing lifetime (fails closed with `.expiredRequestIdReuseForbidden`).
/// - Any altered envelope field for an active `request_id` conflicts fail-closed (`.idempotencyConflict`).
public final class TradePreviewIdempotencyCache: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case acceptedNew
        case idempotentDuplicate
    }

    private struct ScopeKey: Hashable {
        let origin: String
        let pairingId: String
        let accountRef: String
        let requestId: String
    }

    private struct Entry {
        let fullEnvelopeSHA256: String
        let expiresAtMs: Int64
    }

    private let lock = NSLock()
    private let maxEntries: Int
    private var entries: [ScopeKey: Entry] = [:]

    public init(maxEntries: Int = TradePreviewConstants.defaultMaxCacheEntries) {
        self.maxEntries = max(1, maxEntries)
    }

    public func recordOrVerify(
        origin: String,
        pairingId: String,
        accountRef: String,
        requestId: String,
        fullEnvelopeSHA256: String,
        expiresAtMs: Int64,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws -> Outcome {
        lock.lock()
        defer { lock.unlock() }

        let key = ScopeKey(origin: origin, pairingId: pairingId, accountRef: accountRef, requestId: requestId)
        if let existing = entries[key] {
            // Never resurrect an expired request_id within the same pairing lifetime!
            guard nowMs < existing.expiresAtMs else {
                throw TradePreviewError.expiredRequestIdReuseForbidden(requestId: requestId)
            }
            if existing.fullEnvelopeSHA256 == fullEnvelopeSHA256 {
                guard nowMs < expiresAtMs else {
                    throw TradePreviewError.expired
                }
                return .idempotentDuplicate
            }
            throw TradePreviewError.idempotencyConflict(requestId: requestId)
        }

        guard nowMs < expiresAtMs else {
            throw TradePreviewError.expired
        }
        // Fail closed when full: never evict unexpired or tombstoned identities within pairing lifetime.
        guard entries.count < maxEntries else {
            throw TradePreviewError.cacheCapacityExceeded(maxEntries: maxEntries)
        }
        entries[key] = Entry(fullEnvelopeSHA256: fullEnvelopeSHA256, expiresAtMs: expiresAtMs)
        return .acceptedNew
    }

    /// Releases entries only when a pairing itself is explicitly retired/revoked.
    public func clearPairing(pairingId: String) {
        lock.lock()
        defer { lock.unlock() }
        entries = entries.filter { $0.key.pairingId != pairingId }
    }
}

/// Schema-independent, strictly read-only UI projection for `TradePreviewSheetView`.
/// Permanently enforces non-authoritative preview semantics and explicit BTC-leg external wallet boundary.
public struct TradePreviewDisplayModel: Sendable, Equatable {
    public let requestId: String
    public let pairingId: String
    public let accountRef: String
    public let origin: String
    public let participantRole: TradePreviewParticipantRole
    public let btcb2ChainInstanceId: String
    public let btcChainInstanceId: String
    public let btcb2AmountSats: Int64
    public let btcAmountSats: Int64
    public let btcb2FeeCapSats: Int64
    public let btcFeeCapSats: Int64
    public let btcb2DeadlineLabel: String
    public let btcDeadlineLabel: String
    public let intentSHA256: String
    public let expiresAtMs: Int64

    /// Hardcoded non-authoritative safety invariants (never mutable).
    public let modeBanner: String = TradePreviewConstants.modeRegtestFixtureOnly
    public let nonAuthoritativeNotice: String = "NOT A TRADE — NOT AUTHORIZED TO SPEND"
    public let independentBTCWalletRequired: Bool = true
    public let btcVerificationAvailable: Bool = false
    public let canSignOrBroadcast: Bool = false

    /// Sealed `internal` initializer: only `ValidatedTradePreview.decodeAndValidate(...)` can construct a display model.
    internal init(
        requestId: String,
        pairingId: String,
        accountRef: String,
        origin: String,
        participantRole: TradePreviewParticipantRole,
        btcb2ChainInstanceId: String,
        btcChainInstanceId: String,
        btcb2AmountSats: Int64,
        btcAmountSats: Int64,
        btcb2FeeCapSats: Int64,
        btcFeeCapSats: Int64,
        btcb2DeadlineLabel: String,
        btcDeadlineLabel: String,
        intentSHA256: String,
        expiresAtMs: Int64
    ) {
        self.requestId = requestId
        self.pairingId = pairingId
        self.accountRef = accountRef
        self.origin = origin
        self.participantRole = participantRole
        self.btcb2ChainInstanceId = btcb2ChainInstanceId
        self.btcChainInstanceId = btcChainInstanceId
        self.btcb2AmountSats = btcb2AmountSats
        self.btcAmountSats = btcAmountSats
        self.btcb2FeeCapSats = btcb2FeeCapSats
        self.btcFeeCapSats = btcFeeCapSats
        self.btcb2DeadlineLabel = btcb2DeadlineLabel
        self.btcDeadlineLabel = btcDeadlineLabel
        self.intentSHA256 = intentSHA256
        self.expiresAtMs = expiresAtMs
    }
}
