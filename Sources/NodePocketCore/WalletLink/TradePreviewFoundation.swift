import Foundation
import CryptoKit

/// Constants for non-authoritative, read-only `INT-03` synthetic regtest trade-intent preview.
/// Never authorizes order entry, balance reservation, signing, HTLC funding/claim/refund, or broadcast.
public enum TradePreviewConstants {
    public static let protocolId = WalletLinkConstants.protocolId
    public static let operationTradePreview = "trade.preview"
    public static let modeRegtestFixtureOnly = "REGTEST_FIXTURE_ONLY"
    public static let supportedNetwork = "regtest"
    public static let maxSafeInteger: Int64 = WalletLinkConstants.maxSafeIntegerMs // 2^53 - 1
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
    case sameChainAnchorForbidden
    case chainInstanceMismatch(leg: String, expected: String, actual: String)
    case originMismatch(expected: String, actual: String)
    case accountMismatch(expected: String, actual: String)
    case pairingMismatch(expected: String, actual: String)
    case roleMismatch(expected: String, actual: String)
    case expired
    case digestMismatch(expected: String, computed: String)
    case idempotencyConflict(requestId: String)

    public var errorDescription: String? {
        switch self {
        case .malformedJSON(let m): return "Malformed trade-preview JSON: \(m)"
        case .duplicateJSONKey(let k): return "Duplicate JSON key rejected: \(k)"
        case .unknownJSONKey(let k): return "Unknown JSON key rejected: \(k)"
        case .floatingPointForbidden(let n): return "Floating-point number forbidden in trade preview: \(n)"
        case .integerOverflow(let n): return "Integer out of safe range [0, 2^53-1]: \(n)"
        case .invalidEnvelopeField(let m): return "Invalid trade-preview envelope field: \(m)"
        case .sameChainAnchorForbidden: return "BTCB2 and BTC legs must have distinct non-genesis chain_instance_id anchors."
        case .chainInstanceMismatch(let leg, let exp, let act): return "\(leg) chain_instance_id mismatch: expected \(exp), got \(act)"
        case .originMismatch(let exp, let act): return "Origin mismatch: expected \(exp), got \(act)"
        case .accountMismatch(let exp, let act): return "Account mismatch: expected \(exp), got \(act)"
        case .pairingMismatch(let exp, let act): return "Pairing mismatch: expected \(exp), got \(act)"
        case .roleMismatch(let exp, let act): return "Participant role mismatch: expected \(exp), got \(act)"
        case .expired: return "Trade preview has expired."
        case .digestMismatch(let exp, let comp): return "Canonical intent_sha256 mismatch: expected \(exp), computed \(comp)"
        case .idempotencyConflict(let id): return "Conflicting trade-preview payload for existing request_id: \(id)"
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

    public static func canonicalizeAndDigest(rawJSON: Data) throws -> (canonicalJSON: String, sha256Hex: String) {
        let parsed = try parseStrict(from: rawJSON)
        let canonical = canonicalJSONString(for: parsed)
        let digest = SHA256.hash(data: Data(canonical.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (canonical, hex)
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

/// Frozen `INT-03` envelope header fields (schema-independent of the Exchange-owned nested `intent` projection).
public struct TradePreviewEnvelopeHeader: Codable, Sendable, Equatable {
    public let protocolId: String
    public let operation: String
    public let mode: String
    public let requestId: String
    public let pairingId: String
    public let accountRef: String
    public let origin: String
    public let network: String
    public let expiresAtMs: Int64
    public let participantRole: TradePreviewParticipantRole
    public let btcb2ChainInstanceId: String
    public let btcChainInstanceId: String
    public let intentSHA256: String

    enum CodingKeys: String, CodingKey {
        case protocolId = "protocol"
        case operation = "operation"
        case mode = "mode"
        case requestId = "request_id"
        case pairingId = "pairing_id"
        case accountRef = "account_ref"
        case origin = "origin"
        case network = "network"
        case expiresAtMs = "expires_at_ms"
        case participantRole = "participant_role"
        case btcb2ChainInstanceId = "btcb2_chain_instance_id"
        case btcChainInstanceId = "btc_chain_instance_id"
        case intentSHA256 = "intent_sha256"
    }

    public init(
        protocolId: String = TradePreviewConstants.protocolId,
        operation: String = TradePreviewConstants.operationTradePreview,
        mode: String = TradePreviewConstants.modeRegtestFixtureOnly,
        requestId: String,
        pairingId: String,
        accountRef: String,
        origin: String,
        network: String = TradePreviewConstants.supportedNetwork,
        expiresAtMs: Int64,
        participantRole: TradePreviewParticipantRole,
        btcb2ChainInstanceId: String,
        btcChainInstanceId: String,
        intentSHA256: String
    ) {
        self.protocolId = protocolId
        self.operation = operation
        self.mode = mode
        self.requestId = requestId
        self.pairingId = pairingId
        self.accountRef = accountRef
        self.origin = origin
        self.network = network
        self.expiresAtMs = expiresAtMs
        self.participantRole = participantRole
        self.btcb2ChainInstanceId = btcb2ChainInstanceId
        self.btcChainInstanceId = btcChainInstanceId
        self.intentSHA256 = intentSHA256
    }

    public func validate(
        expectedOrigin: String,
        expectedPairingId: String,
        expectedAccountRef: String,
        expectedRole: TradePreviewParticipantRole,
        expectedBTCB2ChainInstanceId: String,
        expectedBTCChainInstanceId: String? = nil,
        rawIntentJSON: Data,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) throws -> String {
        guard protocolId == TradePreviewConstants.protocolId else {
            throw TradePreviewError.invalidEnvelopeField("protocol must equal \(TradePreviewConstants.protocolId)")
        }
        guard operation == TradePreviewConstants.operationTradePreview else {
            throw TradePreviewError.invalidEnvelopeField("operation must equal \(TradePreviewConstants.operationTradePreview)")
        }
        guard mode == TradePreviewConstants.modeRegtestFixtureOnly else {
            throw TradePreviewError.invalidEnvelopeField("mode must equal \(TradePreviewConstants.modeRegtestFixtureOnly)")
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
        guard expiresAtMs > nowMs else {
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
        guard intentSHA256.utf8.count == 64 && intentSHA256.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else {
            throw TradePreviewError.invalidEnvelopeField("intent_sha256 must be 64 lowercase hex characters")
        }

        let (canonical, computedDigest) = try TradePreviewCanonicalJSON.canonicalizeAndDigest(rawJSON: rawIntentJSON)
        guard computedDigest == intentSHA256 else {
            throw TradePreviewError.digestMismatch(expected: intentSHA256, computed: computedDigest)
        }
        return canonical
    }
}

/// Idempotency guard for read-only trade previews:
/// identical `(request_id, intent_sha256)` is idempotent; conflicting digest for same `request_id` fails closed.
public final class TradePreviewIdempotencyCache: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case acceptedNew
        case idempotentDuplicate
    }

    private let lock = NSLock()
    private var seenDigestsByRequestId: [String: String] = [:]

    public init() {}

    public func recordOrVerify(requestId: String, intentSHA256: String) throws -> Outcome {
        lock.lock()
        defer { lock.unlock() }
        if let existing = seenDigestsByRequestId[requestId] {
            if existing == intentSHA256 {
                return .idempotentDuplicate
            }
            throw TradePreviewError.idempotencyConflict(requestId: requestId)
        }
        seenDigestsByRequestId[requestId] = intentSHA256
        return .acceptedNew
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

    public init(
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
