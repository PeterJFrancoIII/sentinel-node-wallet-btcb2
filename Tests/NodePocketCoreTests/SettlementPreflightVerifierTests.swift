import XCTest
import Foundation
@testable import NodePocketCore

final class SettlementPreflightVerifierTests: XCTestCase {
    private static let expectedFixtureSHA256 = "4c6b917094ef8f93ba9b27f2453105d1b5dfd01b191b88a4941b2ac905428dac"
    private static let btcb2Anchor = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    private static let btcAnchor = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
    private static let expectedCanonicalDigest = "56fc83f54c8673472628eac4f75a4c967bde0f0b6c32bddceb00b98678aca68b"
    private static let previewIntentSHA256 = "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652"

    private func loadPinnedExchangeFixtureData() throws -> Data {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("integration/fixtures/int04a_unsigned_settlement_plan_fixture.json")
        return try Data(contentsOf: fixtureURL)
    }

    func testExactByteForByteConformanceAgainstPublishedExchangeINT04AEFixture() throws {
        let rawFixture = try loadPinnedExchangeFixtureData()

        let report = try SettlementPreflightVerifier.verifyConformanceFixture(
            rawFixtureData: rawFixture,
            expectedFixtureSHA256Hex: Self.expectedFixtureSHA256,
            expectedBTCB2ForkAnchor: Self.btcb2Anchor,
            expectedBTCForkAnchor: Self.btcAnchor,
            expectedRole: .maker,
            expectedCanonicalDigestHex: Self.expectedCanonicalDigest
        )

        // Exact byte-for-byte assertions against Exchange's published Rust values (not merely lengths/shapes!)
        XCTAssertEqual(report.canonicalIntentDigestHex, "56fc83f54c8673472628eac4f75a4c967bde0f0b6c32bddceb00b98678aca68b")
        XCTAssertEqual(report.makerAuthPrehashHex, "877c9d39d5ca29297ce14b0cccc01a26b4c4e77853d654e751c4d3db9c7e6433")
        XCTAssertEqual(report.takerAuthPrehashHex, "baaa76c86843ca1c0caa58996e61e74e943be86565dab9edab64f53ca0da4ce4")
        XCTAssertEqual(report.makerAuthPubkeyHex, "02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5")
        XCTAssertEqual(report.takerAuthPubkeyHex, "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798")

        XCTAssertEqual(
            report.btcb2WitnessScriptHex,
            "63a820aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa88210279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798ac6702fa00b1752102c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5ac68"
        )
        XCTAssertEqual(
            report.btcb2P2WSHScriptPubKeyHex,
            "0020b6edc3704ef85dc6b77429870adcc7ede49bfc1a658b70b61fb25eefd11a32d0"
        )
        XCTAssertEqual(
            report.btcb2P2WSHRegtestAddress,
            "bcrt1qkmkuxuzwlpwuddm59xrs4hx8ahjfhlq6vk9hpdslkf0wl5g6xtgq785rmh"
        )

        XCTAssertEqual(
            report.btcWitnessScriptHex,
            "63a820aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa882102c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5ac6702b400b175210279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798ac68"
        )
        XCTAssertEqual(
            report.btcP2WSHScriptPubKeyHex,
            "00204382a425ba25816d0e9d9ef7719aed43cc43c10c725b3418c7d1d61ea5e0c646"
        )
        XCTAssertEqual(
            report.btcP2WSHRegtestAddress,
            "bcrt1qgwp2gfd6ykqk6r5anmmhrxhdg0xy8sgvwfdngxx868tpaf0qcerqdx86hw"
        )

        // Hardcoded offline non-authoritative & crypto capability disclosures
        XCTAssertTrue(report.isNonAuthoritative)
        XCTAssertFalse(report.canSignOrBroadcast)
        XCTAssertFalse(report.secp256k1CurvePointValidationAvailable)
        XCTAssertEqual(report.btcChainVerificationStatus, "EXTERNAL_UNAVAILABLE_SEPARATE_BTC_WALLET_REQUIRED")
    }

    func testInvalidVectorsMutatedFixtureFullBech32ChecksumAndPolicyRejections() throws {
        let rawFixture = try loadPinnedExchangeFixtureData()
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: rawFixture, options: []) as? [String: Any])
        let intentData = try JSONSerialization.data(withJSONObject: try XCTUnwrap(root["intent"]), options: [])
        let intent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: intentData)

        // 1. Mutated fixture bytes rejected by mandatory SHA-256 check
        var mutated = rawFixture
        mutated.append(0x20)
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyConformanceFixture(
            rawFixtureData: mutated,
            expectedFixtureSHA256Hex: Self.expectedFixtureSHA256,
            expectedBTCB2ForkAnchor: Self.btcb2Anchor,
            expectedBTCForkAnchor: Self.btcAnchor,
            expectedRole: .maker,
            expectedCanonicalDigestHex: Self.expectedCanonicalDigest
        )) { err in
            guard case .fixtureHashMismatch = err as? SettlementPreflightError else {
                return XCTFail("Expected fixtureHashMismatch, got \(err)")
            }
        }

        // 2. Wrong BTCB2 fork anchor produces exact Exchange divergent digest and fails canonicalDigestMismatch
        let wrongAnchor = String(repeating: "f", count: 64)
        let divergentDigest = try SettlementPreflightVerifier.canonicalIntentDigestHex(
            intent: intent,
            btcb2ForkAnchor: wrongAnchor,
            btcForkAnchor: Self.btcAnchor
        )
        XCTAssertEqual(divergentDigest, "58c0630b7ba1e85fe6c19e679a4e48a0305b411f8622e986048c5d5e8a33ee17")
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: intent,
            btcb2ForkAnchor: wrongAnchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker,
            claimedCanonicalDigestHex: Self.expectedCanonicalDigest
        )) { err in
            guard case .canonicalDigestMismatch = err as? SettlementPreflightError else {
                return XCTFail("Expected canonicalDigestMismatch, got \(err)")
            }
        }

        // 3. Preview-digest substitution reproduces exact substituted maker prehash and fails closed
        let substitutedPrehash = try SettlementPreflightVerifier.roleAuthorizationPrehashHex(
            role: .maker,
            canonicalIntentDigestHex: Self.previewIntentSHA256
        )
        XCTAssertEqual(substitutedPrehash, "8a6bb46cd49a85f505364c1ceb7f4a716a38c360b3078c8e8492f8ac823af5a1")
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

        // 4. Full vetted BIP-173 Bech32 checksum, HRP, and program-length validation (not prefix-only!)
        XCTAssertTrue(Bech32.validateSegWitV0Address("bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw", expectedHRP: "bcrt"))
        XCTAssertTrue(Bech32.validateSegWitV0Address("bcrt1qkmkuxuzwlpwuddm59xrs4hx8ahjfhlq6vk9hpdslkf0wl5g6xtgq785rmh", expectedHRP: "bcrt"))
        // Flip 1 character in checksum -> MUST fail!
        XCTAssertFalse(Bech32.validateSegWitV0Address("bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpx", expectedHRP: "bcrt"))
        // Mainnet HRP rejected when regtest bcrt expected!
        XCTAssertFalse(Bech32.validateSegWitV0Address("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", expectedHRP: "bcrt"))

        // 5. Mutated intent with corrupted Bech32 destination checksum rejected by economic/policy validator
        let badAddrJSON = String(data: intentData, encoding: .utf8)!.replacingOccurrences(
            of: "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw",
            with: "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpx"
        )
        let badAddrIntent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: Data(badAddrJSON.utf8))
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: badAddrIntent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker
        )) { err in
            guard case .economicPolicyViolation = err as? SettlementPreflightError else {
                return XCTFail("Expected economicPolicyViolation on bad Bech32 checksum, got \(err)")
            }
        }

        // 6. Uncompressed pubkey (04...), off-grid amount, reserve < 1000, cumulative fee < per-phase all rejected
        for (find, replace) in [
            ("02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5", "041111111111111111111111111111111111111111111111111111111111111111"),
            ("50000000", "12345"),
            ("1765710000", "1765707000"),
            ("\"btcb2_recovery_reserve_sats\":2000", "\"btcb2_recovery_reserve_sats\":500"),
            ("\"btcb2_max_fee_cumulative_sats\":3000", "\"btcb2_max_fee_cumulative_sats\":1499")
        ] {
            let mutStr = String(data: intentData, encoding: .utf8)!.replacingOccurrences(of: find, with: replace)
            let mutIntent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: Data(mutStr.utf8))
            XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
                intent: mutIntent,
                btcb2ForkAnchor: Self.btcb2Anchor,
                btcForkAnchor: Self.btcAnchor,
                participantRole: .maker
            ))
        }
    }
}
