import XCTest
import Foundation
import NodePocketCore
@testable import SentinelExchangeWalletIntegration

final class SettlementPreflightVerifierTests: XCTestCase {
    private static let expectedFixtureSHA256 = "4c6b917094ef8f93ba9b27f2453105d1b5dfd01b191b88a4941b2ac905428dac"
    private static let expectedSupplementalSHA256 = "3d65026ea2987ab5e7e7856560cd3328c4b26326cfa334229261c6eb618f1f26"
    private static let btcb2Anchor = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
    private static let btcAnchor = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
    private static let expectedCanonicalDigest = "56fc83f54c8673472628eac4f75a4c967bde0f0b6c32bddceb00b98678aca68b"
    private static let expectedFourKeyCanonicalDigest = "6f11de01b533166f240bd1d0d4a1f0f75262738a466309a65b08db098efe472e"
    private static let previewIntentSHA256 = "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652"

    private func loadPinnedExchangeFixtureData() throws -> Data {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("integration/fixtures/int04a_unsigned_settlement_plan_fixture.json")
        return try Data(contentsOf: fixtureURL)
    }

    private func loadPinnedSupplementalFourKeyFixtureData() throws -> Data {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("integration/fixtures/int04ar_supplemental_four_key_and_bytes_fixture.json")
        return try Data(contentsOf: fixtureURL)
    }

    func testExactByteForByteConformanceAgainstPublishedExchangeINT04AEAndFourKeyFixturesForBothRoles() throws {
        let rawGolden = try loadPinnedExchangeFixtureData()
        let rawSupplemental = try loadPinnedSupplementalFourKeyFixtureData()

        for role in [TradePreviewParticipantRole.maker, TradePreviewParticipantRole.taker] {
            // 1. Verify supplemental 4-key fixture (1079-byte full canonical preimage + 4 distinct keys)
            let (goldenBytesHex, fourKeyReport) = try SettlementPreflightVerifier.verifySupplementalFourKeyFixture(
                rawSupplementalData: rawSupplemental,
                expectedSupplementalSHA256Hex: Self.expectedSupplementalSHA256,
                expectedGoldenSHA256Hex: Self.expectedFixtureSHA256,
                expectedGoldenSerializedBytesLen: 1074,
                expectedFourKeySerializedBytesLen: 1079,
                expectedFourKeyCanonicalDigestHex: Self.expectedFourKeyCanonicalDigest,
                expectedRole: role
            )

            XCTAssertEqual(fourKeyReport.participantRole, role)
            XCTAssertEqual(fourKeyReport.canonicalSerializedBytesLen, 1079)
            XCTAssertEqual(fourKeyReport.canonicalSerializedBytesHex.count, 1079 * 2)
            XCTAssertEqual(fourKeyReport.canonicalIntentDigestHex, Self.expectedFourKeyCanonicalDigest)
            XCTAssertEqual(fourKeyReport.makerAuthPrehashHex, "a94aa8c49101bed7bf47475a9e51a943612b08d1d01c050fb8a0c393a5b21176")
            XCTAssertEqual(fourKeyReport.takerAuthPrehashHex, "d56af30211cc68585c601118968fd0408c12fa6c9b5968839f0c1f4098ebede8")
            XCTAssertEqual(fourKeyReport.makerAuthPubkeyHex, "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798")
            XCTAssertEqual(fourKeyReport.takerAuthPubkeyHex, "02e493dbf1c10d80f3581e4904930b1404cc6c13900ee0758474fa94abe8c4cd13")
            XCTAssertEqual(fourKeyReport.btcb2P2WSHScriptPubKeyHex, "002028c2be217dc4bcd52bd51deb2ba3845a70890a71ee960f99145d3fa44990d4ce")
            XCTAssertEqual(fourKeyReport.btcb2P2WSHRegtestAddress, "bcrt1q9rptugtacj7d2274rh4jhguytfcgjzn3a6tqlxg5t5l6gjvs6n8qlfdc02")
            XCTAssertEqual(fourKeyReport.btcP2WSHScriptPubKeyHex, "002065d50ee2971b79714fb1dd5fa03462db14736892002e432cd188472875402bbb")
            XCTAssertEqual(fourKeyReport.btcP2WSHRegtestAddress, "bcrt1qvh2sac5hrduhzna3m406qdrzmv28x6yjqqhyxtx33prjsa2q9wasx7k647")
            XCTAssertEqual(fourKeyReport.conformanceClassification, "OFFLINE_NONAUTHORITATIVE_WITH_CURVE_POINT_VALIDATION")
            XCTAssertTrue(fourKeyReport.isNonAuthoritative)
            XCTAssertFalse(fourKeyReport.canSignOrBroadcast)
            XCTAssertTrue(fourKeyReport.secp256k1CurvePointValidationAvailable)
            XCTAssertEqual(fourKeyReport.btcChainVerificationStatus, "EXTERNAL_UNAVAILABLE_SEPARATE_BTC_WALLET_REQUIRED")

            // 2. Verify unmodified golden fixture (1074-byte full canonical preimage)
            let report = try SettlementPreflightVerifier.verifyConformanceFixture(
                rawFixtureData: rawGolden,
                expectedFixtureSHA256Hex: Self.expectedFixtureSHA256,
                expectedBTCB2ForkAnchor: Self.btcb2Anchor,
                expectedBTCForkAnchor: Self.btcAnchor,
                expectedRole: role,
                expectedCanonicalDigestHex: Self.expectedCanonicalDigest,
                expectedSerializedBytesHex: goldenBytesHex
            )

            XCTAssertEqual(report.participantRole, role)
            XCTAssertEqual(report.canonicalSerializedBytesLen, 1074)
            XCTAssertEqual(report.canonicalSerializedBytesHex, goldenBytesHex)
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

            XCTAssertEqual(report.conformanceClassification, "OFFLINE_NONAUTHORITATIVE_WITH_CURVE_POINT_VALIDATION")
            XCTAssertTrue(report.isNonAuthoritative)
            XCTAssertFalse(report.canSignOrBroadcast)
            XCTAssertTrue(report.secp256k1CurvePointValidationAvailable)
            XCTAssertEqual(report.btcChainVerificationStatus, "EXTERNAL_UNAVAILABLE_SEPARATE_BTC_WALLET_REQUIRED")
        }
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
        XCTAssertTrue(WalletLinkBech32.validateSegWitV0Address("bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw", expectedHRP: "bcrt"))
        XCTAssertTrue(WalletLinkBech32.validateSegWitV0Address("bcrt1qkmkuxuzwlpwuddm59xrs4hx8ahjfhlq6vk9hpdslkf0wl5g6xtgq785rmh", expectedHRP: "bcrt"))
        // Flip 1 character in checksum -> MUST fail!
        XCTAssertFalse(WalletLinkBech32.validateSegWitV0Address("bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpx", expectedHRP: "bcrt"))
        // Mainnet HRP rejected when regtest bcrt expected!
        XCTAssertFalse(WalletLinkBech32.validateSegWitV0Address("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", expectedHRP: "bcrt"))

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
            ("\"btcb2_max_fee_cumulative_sats\":3000", "\"btcb2_max_fee_cumulative_sats\":1499"),
            ("\"btcb2_refund_locktime_blocks\":250", "\"btcb2_refund_locktime_blocks\":0"),
            ("\"btc_refund_locktime_blocks\":180", "\"btc_refund_locktime_blocks\":0")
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

    func testStrictASTNumericBoolCoercionUnknownKeysP2WSHAllowlistAndVettedInvalidVectors() throws {
        let rawGolden = try loadPinnedExchangeFixtureData()
        let goldenStr = try XCTUnwrap(String(data: rawGolden, encoding: .utf8))

        // 1. Numeric-to-bool coercion ("unsigned_only": 1) MUST fail closed (strict AST, no JSONSerialization)
        let coercedStr = goldenStr.replacingOccurrences(of: "\"unsigned_only\": true", with: "\"unsigned_only\": 1")
        let coercedData = Data(coercedStr.utf8)
        let coercedSHA = TradePreviewCanonicalJSON.sha256Hex(ofCanonicalString: coercedStr)
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyConformanceFixture(
            rawFixtureData: coercedData,
            expectedFixtureSHA256Hex: coercedSHA,
            expectedBTCB2ForkAnchor: Self.btcb2Anchor,
            expectedBTCForkAnchor: Self.btcAnchor,
            expectedRole: .maker,
            expectedCanonicalDigestHex: Self.expectedCanonicalDigest
        )) { err in
            guard case .invalidScopeFlag = err as? SettlementPreflightError else {
                return XCTFail("Expected invalidScopeFlag on numeric-to-bool coercion, got \(err)")
            }
        }

        // 2. Unknown field injected inside intent MUST fail closed via strict recursive AST
        let unknownKeyStr = goldenStr.replacingOccurrences(
            of: "\"market_id\": \"BTCB2-BTC\",",
            with: "\"market_id\": \"BTCB2-BTC\", \"unexpected_extra_field\": \"evil\","
        )
        let unknownKeyData = Data(unknownKeyStr.utf8)
        let unknownKeySHA = TradePreviewCanonicalJSON.sha256Hex(ofCanonicalString: unknownKeyStr)
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyConformanceFixture(
            rawFixtureData: unknownKeyData,
            expectedFixtureSHA256Hex: unknownKeySHA,
            expectedBTCB2ForkAnchor: Self.btcb2Anchor,
            expectedBTCForkAnchor: Self.btcAnchor,
            expectedRole: .maker,
            expectedCanonicalDigestHex: Self.expectedCanonicalDigest
        ))

        // 3. Corrupted Bech32 checksum from supplemental vetted_crypto_invalid_vectors MUST fail
        XCTAssertFalse(WalletLinkBech32.validateSegWitV0Address("bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt081", expectedHRP: "bcrt"))

        // 4. Reconciled P2WSH (0020 + 64 hex) funder SPK accepted; malformed SPK rejected
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: rawGolden, options: []) as? [String: Any])
        let intentData = try JSONSerialization.data(withJSONObject: try XCTUnwrap(root["intent"]), options: [])
        let intentStr = try XCTUnwrap(String(data: intentData, encoding: .utf8))
        let p2wshSPK = "002028c2be217dc4bcd52bd51deb2ba3845a70890a71ee960f99145d3fa44990d4ce"
        let withP2WSH = intentStr.replacingOccurrences(
            of: "0014751e76e8199196d454941c45d1b3a323f1433bd6",
            with: p2wshSPK
        )
        let p2wshIntent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: Data(withP2WSH.utf8))
        let p2wshReport = try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: p2wshIntent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker
        )
        XCTAssertEqual(p2wshReport.conformanceClassification, "OFFLINE_NONAUTHORITATIVE_WITH_CURVE_POINT_VALIDATION")

        let withBadSPK = intentStr.replacingOccurrences(
            of: "0014751e76e8199196d454941c45d1b3a323f1433bd6",
            with: "512028c2be217dc4bcd52bd51deb2ba3845a70890a71ee960f99145d3fa44990d4ce"
        )
        let badSPKIntent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: Data(withBadSPK.utf8))
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
            intent: badSPKIntent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker
        ))

        // 5. Real secp256k1 on-curve point validation via authenticated libsecp256k1 v0.8.0 (INT-04QW H2):
        // Valid 1*G..4*G pass; on-shape non-curve vectors (x >= p, x = 0, x = 5, uncompressed, malformed) MUST fail closed.
        XCTAssertTrue(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798")) // 1*G
        XCTAssertTrue(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5")) // 2*G
        XCTAssertTrue(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("02f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9")) // 3*G
        XCTAssertTrue(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("02e493dbf1c10d80f3581e4904930b1404cc6c13900ee0758474fa94abe8c4cd13")) // 4*G

        let nonCurvePubkey = "02ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
        XCTAssertFalse(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex(nonCurvePubkey))
        XCTAssertFalse(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("020000000000000000000000000000000000000000000000000000000000000000"))
        XCTAssertFalse(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("020000000000000000000000000000000000000000000000000000000000000005"))
        XCTAssertFalse(Secp256k1PubkeyValidator.isValidCompressedPubkeyHex("04" + String(repeating: "11", count: 64)))
        XCTAssertFalse(Secp256k1PubkeyValidator.isValidCompressedPubkey(Data([0x02] + [UInt8](repeating: 0xff, count: 31))))

        // Reject on-shape non-curve pubkey in ANY of the 4 pubkey fields
        for field in ["btcb2_claim_pubkey_hex", "btcb2_refund_pubkey_hex", "btc_claim_pubkey_hex", "btc_refund_pubkey_hex"] {
            var dict = try XCTUnwrap(try JSONSerialization.jsonObject(with: intentData, options: []) as? [String: Any])
            dict[field] = nonCurvePubkey
            let badData = try JSONSerialization.data(withJSONObject: dict, options: [])
            let badIntent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: badData)
            XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlan(
                intent: badIntent,
                btcb2ForkAnchor: Self.btcb2Anchor,
                btcForkAnchor: Self.btcAnchor,
                participantRole: .maker
            )) { err in
                guard case .invalidPubkey = err as? SettlementPreflightError else {
                    return XCTFail("Expected invalidPubkey for non-curve \(field), got \(err)")
                }
            }
        }

        // 6. Fail-closed when curve validator is unavailable
        let validIntent = try JSONDecoder().decode(CanonicalIntentProjectionV1.self, from: intentData)
        XCTAssertThrowsError(try SettlementPreflightVerifier.verifyUnsignedBTCB2SettlementPlanInternal(
            intent: validIntent,
            btcb2ForkAnchor: Self.btcb2Anchor,
            btcForkAnchor: Self.btcAnchor,
            participantRole: .maker,
            curvePointValidator: nil
        )) { err in
            XCTAssertEqual(err as? SettlementPreflightError, .curveValidatorUnavailable)
        }
    }
}
