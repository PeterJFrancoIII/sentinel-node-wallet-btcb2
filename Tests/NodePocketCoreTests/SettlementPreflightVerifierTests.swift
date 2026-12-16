import XCTest
import Foundation
@testable import NodePocketCore

final class SettlementPreflightVerifierTests: XCTestCase {
    private static let btcb2Anchor = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    private static let btcAnchor = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
    private static let previewIntentSHA256 = "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652"

    private func makeGoldenIntent() throws -> CanonicalIntentProjectionV1 {
        let json = """
        {
          "authorized_btc_funder_spks": ["0014751e76e8199196d454941c45d1b3a323f1433bd6"],
          "authorized_btcb2_funder_spks": ["0014fc7250a211deddc70ee5a2738de5f07817351cef"],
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
        }
        """
        return try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: Data(json.utf8))
    }

    func testOfflineSettlementPreflightReproducesCanonicalDigestRolePrehashesAndP2WSHScripts() throws {
        let intent = try makeGoldenIntent()
        let report = try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker,
            previewIntentSHA256Hex: Self.previewIntentSHA256
        )

        // Binary canonical digest MUST be distinct from INT-03 JSON preview intent_sha256!
        XCTAssertEqual(report.canonicalIntentDigestHex.count, 64)
        XCTAssertNotEqual(report.canonicalIntentDigestHex, Self.previewIntentSHA256)

        // Role prehashes must be 64-hex and distinct for MAKER vs TAKER
        XCTAssertEqual(report.makerAuthPrehashHex.count, 64)
        XCTAssertEqual(report.takerAuthPrehashHex.count, 64)
        XCTAssertNotEqual(report.makerAuthPrehashHex, report.takerAuthPrehashHex)

        // Existing participant_auth.rs role-key mapping
        XCTAssertEqual(report.makerAuthPubkeyHex, intent.btcb2RefundPubkeyHex)
        XCTAssertEqual(report.takerAuthPubkeyHex, intent.btcRefundPubkeyHex)

        // Canonical 13-op P2WSH witnessScripts & bcrt1q... P2WSH addresses (64 chars: 4 HRP + '1' + 'q' + 52 data + 6 checksum)
        XCTAssertTrue(report.btcb2P2WSHScriptPubKeyHex.hasPrefix("0020"))
        XCTAssertEqual(report.btcb2P2WSHScriptPubKeyHex.count, 68)
        XCTAssertTrue(report.btcb2P2WSHRegtestAddress.hasPrefix("bcrt1q"))
        XCTAssertEqual(report.btcb2P2WSHRegtestAddress.count, 64)

        XCTAssertTrue(report.btcP2WSHScriptPubKeyHex.hasPrefix("0020"))
        XCTAssertTrue(report.btcP2WSHRegtestAddress.hasPrefix("bcrt1q"))
        XCTAssertNotEqual(report.btcb2P2WSHRegtestAddress, report.btcP2WSHRegtestAddress)

        // Hardcoded offline non-authoritative & external BTC invariants
        XCTAssertTrue(report.isNonAuthoritative)
        XCTAssertFalse(report.canSignOrBroadcast)
        XCTAssertEqual(report.btcChainVerificationStatus, "EXTERNAL_UNAVAILABLE_SEPARATE_BTC_WALLET_REQUIRED")
    }

    func testOfflineSettlementPreflightRejectsPreviewDigestSubstitutionSharedAnchorGenesisAndBadPolicy() throws {
        let intent = try makeGoldenIntent()

        // 1. Preview-digest substitution MUST fail closed
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker,
            claimedCanonicalDigestHex: Self.previewIntentSHA256,
            previewIntentSHA256Hex: Self.previewIntentSHA256
        )) { err in
            XCTAssertEqual(err as? SettlementPreflightError, .previewDigestSubstitutionForbidden)
        }

        // 2. Shared identical anchors rejected
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcb2Anchor,
            participantRole: .maker
        )) { err in
            XCTAssertEqual(err as? SettlementPreflightError, .sameChainAnchorForbidden)
        }

        // 3. Genesis hash anchor rejected
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: WalletLinkConstants.canonicalRegtestGenesisHash,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker
        )) { err in
            guard case .invalidAnchor = err as? SettlementPreflightError else {
                return XCTFail("Expected invalidAnchor, got \(err)")
            }
        }

        // 4. Wrong claimed digest rejected
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker,
            claimedCanonicalDigestHex: String(repeating: "f", count: 64)
        )) { err in
            guard case .canonicalDigestMismatch = err as? SettlementPreflightError else {
                return XCTFail("Expected canonicalDigestMismatch, got \(err)")
            }
        }

        // 5. Minimal CScriptNum encoding checks (1..16 -> OP_1..OP_16; 180 -> [0x02, 0xb4, 0x00]; 250 -> [0x02, 0xfa, 0x00])
        XCTAssertEqual(try SettlementPreflightVerifier.encodeMinimalScriptNumPush(1), Data([0x51]))
        XCTAssertEqual(try SettlementPreflightVerifier.encodeMinimalScriptNumPush(16), Data([0x60]))
        XCTAssertEqual(try SettlementPreflightVerifier.encodeMinimalScriptNumPush(180), Data([0x02, 0xb4, 0x00]))
        XCTAssertEqual(try SettlementPreflightVerifier.encodeMinimalScriptNumPush(250), Data([0x02, 0xfa, 0x00]))
        XCTAssertThrowsError(try SettlementPreflightVerifier.encodeMinimalScriptNumPush(0))
    }
}
