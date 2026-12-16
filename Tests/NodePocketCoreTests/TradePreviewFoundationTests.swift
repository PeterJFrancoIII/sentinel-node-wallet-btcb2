import XCTest
import Foundation
@testable import NodePocketCore

final class TradePreviewFoundationTests: XCTestCase {
    private static let btcb2Anchor = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    private static let btcAnchor = "9988776655443322110099887766554433221100998877665544332211009988"

    func testRecursiveRFC8785CanonicalizationAndDigest() throws {
        let raw = Data("""
        {
          "z_outer": 42,
          "a_nested": {
            "b": "two",
            "a": 1000
          }
        }
        """.utf8)
        let (canonical, digest) = try TradePreviewCanonicalJSON.canonicalizeAndDigest(rawJSON: raw)
        XCTAssertEqual(canonical, "{\"a_nested\":{\"a\":1000,\"b\":\"two\"},\"z_outer\":42}")
        XCTAssertEqual(digest.count, 64)

        // Different whitespace/key ordering produces identical canonical JSON & digest
        let reordered = Data("{\"a_nested\":{\"a\":1000,\"b\":\"two\"},\"z_outer\":42}".utf8)
        let (canonical2, digest2) = try TradePreviewCanonicalJSON.canonicalizeAndDigest(rawJSON: reordered)
        XCTAssertEqual(canonical, canonical2)
        XCTAssertEqual(digest, digest2)
    }

    func testStrictParserRejectsNestedDuplicatesFloatsAndIntegerOverflow() throws {
        // Nested duplicate key
        let dupNested = Data("{\"outer\":{\"k\":1,\"k\":2}}".utf8)
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: dupNested)) { err in
            XCTAssertEqual(err as? TradePreviewError, .duplicateJSONKey("k"))
        }

        // Floating-point forbidden
        let floatNum = Data("{\"amount\":1.5}".utf8)
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: floatNum)) { err in
            XCTAssertEqual(err as? TradePreviewError, .floatingPointForbidden("1.5"))
        }

        let sciNum = Data("{\"amount\":1e5}".utf8)
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: sciNum)) { err in
            XCTAssertEqual(err as? TradePreviewError, .floatingPointForbidden("1e5"))
        }

        // Integer > 2^53 - 1 forbidden
        let overflowNum = Data("{\"amount\":9007199254740992}".utf8)
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: overflowNum)) { err in
            XCTAssertEqual(err as? TradePreviewError, .integerOverflow("9007199254740992"))
        }

        // Negative integer forbidden
        let negNum = Data("{\"amount\":-1}".utf8)
        XCTAssertThrowsError(try TradePreviewCanonicalJSON.parseStrict(from: negNum)) { err in
            XCTAssertEqual(err as? TradePreviewError, .integerOverflow("-1"))
        }

        // Exact 2^53 - 1 accepted
        let maxSafe = Data("{\"amount\":9007199254740991}".utf8)
        let parsed = try TradePreviewCanonicalJSON.parseStrict(from: maxSafe)
        XCTAssertEqual(TradePreviewCanonicalJSON.canonicalJSONString(for: parsed), "{\"amount\":9007199254740991}")
    }

    func testEnvelopeHeaderValidationAndNegativeCases() throws {
        let intentRaw = Data("{\"btcb2_sats\":100000,\"btc_sats\":50000}".utf8)
        let (_, intentDigest) = try TradePreviewCanonicalJSON.canonicalizeAndDigest(rawJSON: intentRaw)
        let now: Int64 = 1_765_000_000_000

        func makeHeader(
            mode: String = TradePreviewConstants.modeRegtestFixtureOnly,
            network: String = "regtest",
            origin: String = "https://localhost:18443",
            pairingId: String = "pair_001",
            accountRef: String = "acctref_001",
            role: TradePreviewParticipantRole = .maker,
            btcb2Id: String = Self.btcb2Anchor,
            btcId: String = Self.btcAnchor,
            expiresAtMs: Int64 = now + 60_000,
            digest: String = intentDigest
        ) -> TradePreviewEnvelopeHeader {
            TradePreviewEnvelopeHeader(
                mode: mode,
                requestId: "req_preview_001",
                pairingId: pairingId,
                accountRef: accountRef,
                origin: origin,
                network: network,
                expiresAtMs: expiresAtMs,
                participantRole: role,
                btcb2ChainInstanceId: btcb2Id,
                btcChainInstanceId: btcId,
                intentSHA256: digest
            )
        }

        // Valid envelope succeeds
        let canonical = try makeHeader().validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_001",
            expectedAccountRef: "acctref_001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            expectedBTCChainInstanceId: Self.btcAnchor,
            rawIntentJSON: intentRaw,
            nowMs: now
        )
        XCTAssertEqual(canonical, "{\"btc_sats\":50000,\"btcb2_sats\":100000}")

        // Tampered intent rejected via digestMismatch
        let tamperedIntent = Data("{\"btcb2_sats\":100001,\"btc_sats\":50000}".utf8)
        XCTAssertThrowsError(try makeHeader().validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_001",
            expectedAccountRef: "acctref_001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            rawIntentJSON: tamperedIntent,
            nowMs: now
        )) { err in
            guard case .digestMismatch = err as? TradePreviewError else {
                return XCTFail("Expected digestMismatch, got \(err)")
            }
        }

        // Same chain_instance_id for BTCB2 and BTC rejected (no invented common chain)
        XCTAssertThrowsError(try makeHeader(btcb2Id: Self.btcb2Anchor, btcId: Self.btcb2Anchor).validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_001",
            expectedAccountRef: "acctref_001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            rawIntentJSON: intentRaw,
            nowMs: now
        )) { err in
            XCTAssertEqual(err as? TradePreviewError, .sameChainAnchorForbidden)
        }

        // Wrong role, wrong network, expired all rejected
        XCTAssertThrowsError(try makeHeader(role: .taker).validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_001",
            expectedAccountRef: "acctref_001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            rawIntentJSON: intentRaw,
            nowMs: now
        ))
        XCTAssertThrowsError(try makeHeader(network: "mainnet").validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_001",
            expectedAccountRef: "acctref_001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            rawIntentJSON: intentRaw,
            nowMs: now
        ))
        XCTAssertThrowsError(try makeHeader(expiresAtMs: now - 1).validate(
            expectedOrigin: "https://localhost:18443",
            expectedPairingId: "pair_001",
            expectedAccountRef: "acctref_001",
            expectedRole: .maker,
            expectedBTCB2ChainInstanceId: Self.btcb2Anchor,
            rawIntentJSON: intentRaw,
            nowMs: now
        ))
    }

    func testIdempotencyCacheAndDisplayModelSafetyInvariants() throws {
        let cache = TradePreviewIdempotencyCache()
        let digestA = String(repeating: "a", count: 64)
        let digestB = String(repeating: "b", count: 64)

        XCTAssertEqual(try cache.recordOrVerify(requestId: "req_1", intentSHA256: digestA), .acceptedNew)
        XCTAssertEqual(try cache.recordOrVerify(requestId: "req_1", intentSHA256: digestA), .idempotentDuplicate)
        XCTAssertThrowsError(try cache.recordOrVerify(requestId: "req_1", intentSHA256: digestB)) { err in
            XCTAssertEqual(err as? TradePreviewError, .idempotencyConflict(requestId: "req_1"))
        }

        let display = TradePreviewDisplayModel(
            requestId: "req_1",
            pairingId: "pair_1",
            accountRef: "acctref_1",
            origin: "https://localhost:18443",
            participantRole: .maker,
            btcb2ChainInstanceId: Self.btcb2Anchor,
            btcChainInstanceId: Self.btcAnchor,
            btcb2AmountSats: 100_000,
            btcAmountSats: 50_000,
            btcb2FeeCapSats: 2_000,
            btcFeeCapSats: 2_000,
            btcb2DeadlineLabel: "height 250",
            btcDeadlineLabel: "height 180",
            intentSHA256: digestA,
            expiresAtMs: 1_893_456_000_000
        )
        XCTAssertEqual(display.modeBanner, "REGTEST_FIXTURE_ONLY")
        XCTAssertTrue(display.independentBTCWalletRequired)
        XCTAssertFalse(display.btcVerificationAvailable)
        XCTAssertFalse(display.canSignOrBroadcast)
    }
}
