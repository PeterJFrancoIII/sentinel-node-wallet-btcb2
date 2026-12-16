import XCTest
import Foundation
import NodePocketCore
@testable import SentinelExchangeWalletIntegration

final class TradePreviewFoundationTests: XCTestCase {
    private static let btcb2Anchor = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    private static let btcAnchor = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
    private static let expectedGoldenIntentSHA256 = "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652"

    /// Exact published `envelope` from Exchange `evidence/int03_trade_preview_v1_golden_fixture.json`
    /// (commit `894c38031e8462c15eedaef99007f36f40eea007`, file SHA-256 `a60dae0baac8b2f7850d5b9a252dcc8a090949fbd50c12775a4ee3cf04e7aea8`).
    private static let goldenEnvelopeJSON = """
    {
      "account_ref": "acctref_maker_synth_0001",
      "authoritative": false,
      "btc_chain_instance_id": "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39",
      "btc_leg_disclosure": "BTC leg requires an independent supported BTC wallet; Knots Wallet controls BTCB2 only and BTC verification is unavailable unless independently evidenced.",
      "btcb2_chain_instance_id": "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b",
      "expires_at_ms": 1765700300000,
      "intent": {
        "authorized_btc_funder_spks": [
          "0014751e76e8199196d454941c45d1b3a323f1433bd6"
        ],
        "authorized_btcb2_funder_spks": [
          "0014fc7250a211deddc70ee5a2738de5f07817351cef"
        ],
        "btc_claim_dest_addr": "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw",
        "btc_claim_pubkey_hex": "02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5",
        "btc_expected_deadline_unix_s": 1765706400,
        "btc_max_fee_cumulative_sats": 3000,
        "btc_max_fee_per_phase_sats": 1500,
        "btc_recovery_reserve_sats": 2000,
        "btc_refund_dest_addr": "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
        "btc_refund_locktime_blocks": 180,
        "btc_refund_pubkey_hex": "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
        "btcb2_claim_dest_addr": "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
        "btcb2_claim_pubkey_hex": "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
        "btcb2_expected_deadline_unix_s": 1765710000,
        "btcb2_max_fee_cumulative_sats": 3000,
        "btcb2_max_fee_per_phase_sats": 1500,
        "btcb2_recovery_reserve_sats": 2000,
        "btcb2_refund_dest_addr": "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw",
        "btcb2_refund_locktime_blocks": 250,
        "btcb2_refund_pubkey_hex": "02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5",
        "hashlock_hex": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "maker_id": "acctref_maker_synth_0001",
        "market_id": "BTCB2-BTC",
        "policy_version": "SENTINEL_HTLC_INTENT_POLICY_V1",
        "qty": {
          "base_atomic": 50000000,
          "price_ticks": 1000,
          "qty_lots": 5,
          "quote_atomic": 5000
        },
        "settlement_id": "synth-settle-int03-0001",
        "taker_id": "acctref_taker_synth_0002"
      },
      "intent_sha256": "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652",
      "mode": "REGTEST_FIXTURE_ONLY",
      "network": "regtest",
      "operation": "trade.preview",
      "origin": "https://localhost:18443",
      "pairing_id": "pair_int03_synth_0001",
      "participant_role": "maker",
      "protocol": "sentinel-wallet-link/v1",
      "request_id": "req_int03_preview_0001"
    }
    """

    func testExchangePublishedGoldenFixtureExactConformanceAndRealClockExpiry() throws {
        let (env, canonicalIntent, computedDigest, fullEnvDigest) = try TradePreviewEnvelopeV1.decodeStrict(
            from: Data(Self.goldenEnvelopeJSON.utf8)
        )
        XCTAssertEqual(computedDigest, Self.expectedGoldenIntentSHA256)
        XCTAssertEqual(env.intentSHA256, Self.expectedGoldenIntentSHA256)
        XCTAssertEqual(fullEnvDigest.count, 64)
        XCTAssertTrue(canonicalIntent.hasPrefix("{\"authorized_btc_funder_spks\":"))

        // 1. Fixed historical test clock (now < expires_at_ms) PASSES
        try env.validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_int03_synth_0001",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            expectedBTCChainInstanceId: Self.btcAnchor,
            computedIntentSHA256: computedDigest,
            nowMs: 1_765_700_200_000
        )

        // 2. Display model preserves non-authoritative & BTC-leg-external invariants
        let display = env.toDisplayModel()
        XCTAssertEqual(display.btcb2AmountSats, 50_000_000)
        XCTAssertEqual(display.btcAmountSats, 5_000)
        XCTAssertEqual(display.modeBanner, "REGTEST_FIXTURE_ONLY")
        XCTAssertTrue(display.independentBTCWalletRequired)
        XCTAssertFalse(display.btcVerificationAvailable)
        XCTAssertFalse(display.canSignOrBroadcast)

        // 3. Exact boundary now == expires_at_ms REJECTED fail-closed
        XCTAssertThrowsError(try env.validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_int03_synth_0001",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            expectedBTCChainInstanceId: Self.btcAnchor,
            computedIntentSHA256: computedDigest,
            nowMs: 1_765_700_300_000
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .expired)
        }

        // 4. Real current wall-clock time REJECTS historical golden fixture as expired
        XCTAssertThrowsError(try env.validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_int03_synth_0001",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            expectedBTCChainInstanceId: Self.btcAnchor,
            computedIntentSHA256: computedDigest
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .expired)
        }
    }

    func testInvalidEconomicTermsRejectedEvenWithRecomputedDigest() throws {
        func mutateIntentAndRecomputeDigest(_ mutator: (String) -> String) throws {
            let mutatedRaw = mutator(Self.goldenEnvelopeJSON)
            // Compute new digest of mutated intent and inject into envelope so digest check passes
            let ast = try TradePreviewCanonicalJSON.parseStrict(from: Data(mutatedRaw.utf8))
            guard case .object(let members) = ast,
                  let intentVal = members.first(where: { $0.key == "intent" })?.value else {
                XCTFail("Missing intent")
                return
            }
            let newDigest = TradePreviewCanonicalJSON.sha256Hex(ofCanonicalString: TradePreviewCanonicalJSON.canonicalJSONString(for: intentVal))
            let withNewDigest = mutatedRaw.replacingOccurrences(of: Self.expectedGoldenIntentSHA256, with: newDigest)
            let (env, _, computed, _) = try TradePreviewEnvelopeV1.decodeStrict(from: Data(withNewDigest.utf8))
            XCTAssertEqual(computed, newDigest)
            try env.validate(
                expectedOrigin: "https://localhost:18443",
                expectedPairingId: "pair_int03_synth_0001",
                expectedAccountRef: "acctref_maker_synth_0001",
                expectedRole: .maker,
                expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
                expectedBTCChainInstanceId: Self.btcAnchor,
                computedIntentSHA256: computed,
                nowMs: 1_765_700_200_000
            )
        }

        // 1. Candidate B grid mismatch (base_atomic != qty_lots * 10_000_000)
        XCTAssertThrowsError(try mutateIntentAndRecomputeDigest {
            $0.replacingOccurrences(of: "\"base_atomic\": 50000000", with: "\"base_atomic\": 50000001")
        }) { err in
            guard case .economicPolicyViolation = err as? TradePreviewError else {
                return XCTFail("Expected economicPolicyViolation, got \(err)")
            }
        }

        // 2. Cross-chain deadline margin under 1800s
        XCTAssertThrowsError(try mutateIntentAndRecomputeDigest {
            $0.replacingOccurrences(of: "\"btcb2_expected_deadline_unix_s\": 1765710000", with: "\"btcb2_expected_deadline_unix_s\": 1765707000")
        }) { err in
            guard case .economicPolicyViolation = err as? TradePreviewError else {
                return XCTFail("Expected economicPolicyViolation, got \(err)")
            }
        }

        // 3. Recovery reserve below 1000 sats
        XCTAssertThrowsError(try mutateIntentAndRecomputeDigest {
            $0.replacingOccurrences(of: "\"btcb2_recovery_reserve_sats\": 2000", with: "\"btcb2_recovery_reserve_sats\": 500")
        }) { err in
            guard case .economicPolicyViolation = err as? TradePreviewError else {
                return XCTFail("Expected economicPolicyViolation, got \(err)")
            }
        }

        // 4. maker_id == taker_id
        XCTAssertThrowsError(try mutateIntentAndRecomputeDigest {
            $0.replacingOccurrences(of: "\"taker_id\": \"acctref_taker_synth_0002\"", with: "\"taker_id\": \"acctref_maker_synth_0001\"")
        }) { err in
            guard case .economicPolicyViolation = err as? TradePreviewError else {
                return XCTFail("Expected economicPolicyViolation, got \(err)")
            }
        }
    }

    func testStrictDecoderAndEnvelopeRejectDuplicatesUnknownKeysFloatsOverflowAuthoritativeAndDisclosure() throws {
        // Nested duplicate key inside intent.qty
        let dupQty = Self.goldenEnvelopeJSON.replacingOccurrences(of: "\"qty_lots\": 5,", with: "\"qty_lots\": 5, \"qty_lots\": 6,")
        XCTAssertThrowsError(try TradePreviewEnvelopeV1.decodeStrict(from: Data(dupQty.utf8))) { err in
            XCTAssertEqual(err as? TradePreviewError, .duplicateJSONKey("qty_lots"))
        }

        // Unknown key inside intent
        let unknownIntentKey = Self.goldenEnvelopeJSON.replacingOccurrences(of: "\"market_id\": \"BTCB2-BTC\",", with: "\"market_id\": \"BTCB2-BTC\", \"extra_cmd\": \"spend\",")
        XCTAssertThrowsError(try TradePreviewEnvelopeV1.decodeStrict(from: Data(unknownIntentKey.utf8))) { err in
            XCTAssertEqual(err as? TradePreviewError, .unknownJSONKey("extra_cmd"))
        }

        // Floating-point & overflow > 2^53 - 1
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: Data("{\"v\":1.5}".utf8))) { err in
            XCTAssertEqual(err as? TradePreviewError, .floatingPointForbidden("1.5"))
        }
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: Data("{\"v\":9007199254740992}".utf8))) { err in
            XCTAssertEqual(err as? TradePreviewError, .integerOverflow("9007199254740992"))
        }

        // authoritative == true rejected
        let authTrue = Self.goldenEnvelopeJSON.replacingOccurrences(of: "\"authoritative\": false", with: "\"authoritative\": true")
        let (authEnv, _, authDigest, _) = try TradePreviewEnvelopeV1.decodeStrict(from: Data(authTrue.utf8))
        XCTAssertThrowsError(try authEnv.validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_int03_synth_0001",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            computedIntentSHA256: authDigest,
            nowMs: 1_765_700_200_000
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .authoritativePreviewForbidden)
        }

        // Altered btc_leg_disclosure rejected
        let badDisclosure = Self.goldenEnvelopeJSON.replacingOccurrences(
            of: TradePreviewConstants.fixedBTCLegDisclosure,
            with: "BTC verified by BTCB2 node"
        )
        let (discEnv, _, discDigest, _) = try TradePreviewEnvelopeV1.decodeStrict(from: Data(badDisclosure.utf8))
        XCTAssertThrowsError(try discEnv.validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_int03_synth_0001",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            computedIntentSHA256: discDigest,
            nowMs: 1_765_700_200_000
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .btcLegDisclosureMismatch)
        }
    }

    func testScopedFullEnvelopeIdempotencyAndTradePreviewRequestExactKeys() throws {
        let cache = TradePreviewIdempotencyCache(maxEntries: 2)
        let now: Int64 = 1_765_700_200_000
        let exp: Int64 = 1_765_700_300_000

        let (_, _, _, fullDigest1) = try TradePreviewEnvelopeV1.decodeStrict(from: Data(Self.goldenEnvelopeJSON.utf8))
        // Altered expires_at_ms keeps intent_sha256 identical but MUST change fullEnvelopeSHA256 and conflict!
        let alteredExpiryJSON = Self.goldenEnvelopeJSON.replacingOccurrences(of: "1765700300000", with: "1765700399000")
        let (_, _, _, fullDigest2) = try TradePreviewEnvelopeV1.decodeStrict(from: Data(alteredExpiryJSON.utf8))
        XCTAssertNotEqual(fullDigest1, fullDigest2)

        XCTAssertEqual(try cache.recordOrVerify(
            origin: "https://localhost:18443", pairingId: "pair_1", accountRef: "acct_1",
            requestId: "req_1", fullEnvelopeSHA256: fullDigest1, expiresAtMs: exp, nowMs: now
        ), .acceptedNew)
        XCTAssertEqual(try cache.recordOrVerify(
            origin: "https://localhost:18443", pairingId: "pair_1", accountRef: "acct_1",
            requestId: "req_1", fullEnvelopeSHA256: fullDigest1, expiresAtMs: exp, nowMs: now
        ), .idempotentDuplicate)
        XCTAssertThrowsError(try cache.recordOrVerify(
            origin: "https://localhost:18443", pairingId: "pair_1", accountRef: "acct_1",
            requestId: "req_1", fullEnvelopeSHA256: fullDigest2, expiresAtMs: exp + 99_000, nowMs: now
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .idempotencyConflict(requestId: "req_1"))
        }

        // Exact 3-field POST /api/v1/wallet-link/trade-preview request
        let req = WalletLinkTradePreviewRequest(pairingId: "pair_1", requestId: "req_1")
        let dict = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(req)) as? [String: Any]
        XCTAssertEqual(Set(dict.map { Array($0.keys) } ?? []), Set(["protocol", "pairing_id", "request_id"]))
        XCTAssertEqual(dict?["protocol"] as? String, "sentinel-wallet-link/v1")

        // Expired request_id CANNOT be resurrected within the same pairing lifetime
        XCTAssertThrowsError(try cache.recordOrVerify(
            origin: "https://localhost:18443", pairingId: "pair_1", accountRef: "acct_1",
            requestId: "req_1", fullEnvelopeSHA256: fullDigest2, expiresAtMs: exp + 99_000, nowMs: exp + 1
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .expiredRequestIdReuseForbidden(requestId: "req_1"))
        }

        // Bounded capacity fails closed WITHOUT evicting unexpired identities
        XCTAssertEqual(try cache.recordOrVerify(
            origin: "https://localhost:18443", pairingId: "pair_1", accountRef: "acct_1",
            requestId: "req_2", fullEnvelopeSHA256: fullDigest2, expiresAtMs: exp + 50_000, nowMs: now
        ), .acceptedNew)
        XCTAssertThrowsError(try cache.recordOrVerify(
            origin: "https://localhost:18443", pairingId: "pair_1", accountRef: "acct_1",
            requestId: "req_3", fullEnvelopeSHA256: fullDigest2, expiresAtMs: exp + 60_000, nowMs: now
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .cacheCapacityExceeded(maxEntries: 2))
        }
    }

    func testClientFetchTradePreviewEnforcesValidatedOnlyBoundaryRequestIdAndContextBinding() async throws {
        final class StubPreviewProtocol: URLProtocol {
            nonisolated(unsafe) static var responseData: Data = Data()
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Self.responseData)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubPreviewProtocol.self]
        let origin = "https://localhost:18443"
        let client = try WalletLinkClient(trustedOrigins: [origin], urlSession: URLSession(configuration: cfg))
        let cache = TradePreviewIdempotencyCache(maxEntries: 8)
        let now: Int64 = 1_765_700_200_000
        StubPreviewProtocol.responseData = Data(Self.goldenEnvelopeJSON.utf8)

        // 1. Valid fetch returns ValidatedTradePreview + displayModel
        let validated = try await client.fetchTradePreview(
            origin: origin,
            pairingId: "pair_int03_synth_0001",
            requestId: "req_int03_preview_0001",
            deviceCredential: "cred_123",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            expectedBTCChainInstanceId: Self.btcAnchor,
            idempotencyCache: cache,
            nowMs: now
        )
        XCTAssertEqual(validated.idempotencyOutcome, .acceptedNew)
        XCTAssertEqual(validated.displayModel.btcb2AmountSats, 50_000_000)
        XCTAssertFalse(validated.displayModel.canSignOrBroadcast)

        // Exact repeat returns .idempotentDuplicate
        let repeated = try await client.fetchTradePreview(
            origin: origin,
            pairingId: "pair_int03_synth_0001",
            requestId: "req_int03_preview_0001",
            deviceCredential: "cred_123",
            expectedAccountRef: "acctref_maker_synth_0001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            expectedBTCChainInstanceId: Self.btcAnchor,
            idempotencyCache: cache,
            nowMs: now
        )
        XCTAssertEqual(repeated.idempotencyOutcome, .idempotentDuplicate)

        // 2. Wrong response request_id rejected fail-closed (no ValidatedTradePreview constructed)
        do {
            _ = try await client.fetchTradePreview(
                origin: origin,
                pairingId: "pair_int03_synth_0001",
                requestId: "req_different_local_id",
                deviceCredential: "cred_123",
                expectedAccountRef: "acctref_maker_synth_0001",
                expectedRole: .maker,
                expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
                expectedBTCChainInstanceId: Self.btcAnchor,
                idempotencyCache: cache,
                nowMs: now
            )
            XCTFail("Expected requestIdMismatch")
        } catch let err as TradePreviewError {
            XCTAssertEqual(err, .requestIdMismatch(expected: "req_different_local_id", actual: "req_int03_preview_0001"))
        }

        // 3. Context substitution (wrong expectedAccountRef) rejected fail-closed
        do {
            _ = try await client.fetchTradePreview(
                origin: origin,
                pairingId: "pair_int03_synth_0001",
                requestId: "req_int03_preview_0001",
                deviceCredential: "cred_123",
                expectedAccountRef: "acctref_other_victim",
                expectedRole: .maker,
                expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
                expectedBTCChainInstanceId: Self.btcAnchor,
                idempotencyCache: cache,
                nowMs: now
            )
            XCTFail("Expected accountMismatch")
        } catch let err as TradePreviewError {
            XCTAssertEqual(err, .accountMismatch(expected: "acctref_other_victim", actual: "acctref_maker_synth_0001"))
        }
    }
}
