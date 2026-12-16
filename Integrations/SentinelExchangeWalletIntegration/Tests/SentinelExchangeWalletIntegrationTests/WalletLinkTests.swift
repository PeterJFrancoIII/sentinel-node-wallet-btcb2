import XCTest
import Foundation
import Darwin
import NodePocketCore
@testable import SentinelExchangeWalletIntegration

final class WalletLinkTests: XCTestCase {

    private static let sampleCheckpointHash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    // Historical Exchange INT-02E vector (MSG:sentinel-integration-int02e-exchange-prototype-receipt-20261216-gemini4neon-02)
    private static let historicalExchangeAddress = "bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw"
    private static let historicalExchangeMessage = "sentinel-wallet-link/v1:address.prove\n{\"account_ref\":\"acctref_0123456789abcdef01234567\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"4749eb8b297ca1304cf861dad2dad64389168e45a30af331f5be262fa27822b0\",\"expires_at_ms\":1765700300000,\"network\":\"regtest\",\"nonce\":\"00112233445566778899aabbccddeeff\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_000102030405060708090a0b0c0d0e0f\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_0102030405060708090a0b0c\",\"scope\":\"ownership_proof\",\"wallet_address\":\"bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw\"}"
    private static let historicalExchangeProofB64 = "AkgwRQIhANbU3VEfXHAakSYhdOsyl7l7Zwdc+Dsvzp206e6iIQ4yAiBwCHrqTOMH6Ht16uyZ4gMeUzQjIUf0SLPoa/okjX6pJQEhA081W9y3zAr3KO88zrlhXZBoS7Wyyl+FmrDwtwQHWHGq"

    // Historical Wallet INT-02W vector (MSG:knots-wallet-int02w-pairing-prototype-receipt-20261215)
    private static let historicalWalletAddress = "bcrt1qpn8ezw43cl3nt25v4ff04nceg00xd7rh0g5mur"
    private static let historicalWalletCanonicalJSON = "{\"account_ref\":\"acct_regtest_001\",\"address\":\"bcrt1qpn8ezw43cl3nt25v4ff04nceg00xd7rh0g5mur\",\"approved_scope\":\"ownership_proof\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"btcb2-regtest-genesis-0f9188f13cb7b2c7\",\"expires_at_ms\":1893456000000,\"network\":\"regtest\",\"nonce\":\"nonce_int02w_det_0001\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_int02w_det_0001\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_int02w_det_0001\"}"
    private static let historicalWalletMessage = "sentinel-wallet-link/v1:address.prove\n" + historicalWalletCanonicalJSON
    private static let historicalWalletProofB64 = "AkcwRAIgHxdMqeslffZ/FvagneGK1oFaUTqwY/xPuxLLvAyOotkCIEbId+nHeaeBLVv/Appt3u1+g3nT3wjStkHnVihdSeYgASEDrHi35KQm5FARmcm2KGrMcsR2eNUGD7iLyg8QtJe2+5U="

    private func makeSampleChallenge(
        origin: String = "https://exchange.sentineldefensetechnologies.co.za",
        pairingId: String = "pair_int02rw_001",
        requestId: String = "req_int02rw_001",
        accountRef: String = "acct_regtest_001",
        chainId: String = "BTCB2",
        network: String = "regtest",
        chainInstanceId: String = WalletLinkTests.sampleCheckpointHash,
        walletAddress: String = "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
        nonce: String = "nonce_001",
        expiresAtMs: Int64 = 1_893_456_000_000
    ) -> WalletLinkChallenge {
        WalletLinkChallenge(
            pairingId: pairingId,
            requestId: requestId,
            origin: origin,
            accountRef: accountRef,
            chainId: chainId,
            network: network,
            chainInstanceId: chainInstanceId,
            walletAddress: walletAddress,
            nonce: nonce,
            expiresAtMs: expiresAtMs
        )
    }

    func testCanonicalJSONAndDomainSeparationDeterministicINT02R() throws {
        let challenge = makeSampleChallenge()
        let canonical = try WalletLinkCanonicalJSON.canonicalJSONString(for: challenge)
        let expected = "{\"account_ref\":\"acct_regtest_001\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"\(Self.sampleCheckpointHash)\",\"expires_at_ms\":1893456000000,\"network\":\"regtest\",\"nonce\":\"nonce_001\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_int02rw_001\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_int02rw_001\",\"scope\":\"ownership_proof\",\"wallet_address\":\"bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n\"}"
        XCTAssertEqual(canonical, expected)

        let msg = try WalletLinkCanonicalJSON.domainSeparatedMessage(for: challenge)
        XCTAssertTrue(msg.hasPrefix("sentinel-wallet-link/v1:address.prove\n"))
        XCTAssertFalse(msg.hasSuffix("\n"))
        XCTAssertEqual(msg, "sentinel-wallet-link/v1:address.prove\n" + expected)

        // Optional server signing_message byte-for-byte check
        XCTAssertEqual(try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(msg, against: challenge), msg)
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(msg + "\n", against: challenge)) { err in
            XCTAssertEqual(err as? WalletLinkError, .signingMessageMismatch)
        }
    }

    func testStrictChallengeDecoderRejectsLegacyAliasesDuplicateKeysUnknownKeysAndFloatExpiry() throws {
        let base = try WalletLinkCanonicalJSON.canonicalJSONString(for: makeSampleChallenge())

        // Valid round-trip
        let parsed = try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(base.utf8))
        XCTAssertEqual(parsed.pairingId, "pair_int02rw_001")
        XCTAssertEqual(parsed.walletAddress, "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n")
        XCTAssertEqual(parsed.scope, "ownership_proof")

        // Legacy INT-02W aliases (`address` / `approved_scope`) MUST be rejected fail-closed
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(Self.historicalWalletCanonicalJSON.utf8))) { err in
            XCTAssertEqual(err as? WalletLinkError, .unknownJSONKey("address"))
        }

        // Duplicate key rejected
        let dupJSON = base.replacingOccurrences(of: "\"nonce\":\"nonce_001\"", with: "\"nonce\":\"nonce_001\",\"nonce\":\"evil\"")
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(dupJSON.utf8))) { err in
            XCTAssertEqual(err as? WalletLinkError, .duplicateJSONKey("nonce"))
        }

        // Unknown key rejected
        let unknownJSON = base.replacingOccurrences(of: "\"nonce\":\"nonce_001\"", with: "\"nonce\":\"nonce_001\",\"extra_exec\":\"rm\"")
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(unknownJSON.utf8))) { err in
            XCTAssertEqual(err as? WalletLinkError, .unknownJSONKey("extra_exec"))
        }

        // Floating-point expires_at_ms rejected
        let floatJSON = base.replacingOccurrences(of: "1893456000000", with: "1893456000000.5")
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(floatJSON.utf8)))
    }

    func testProofRequestExactFieldsAndWitnessValidator() throws {
        let req = WalletLinkProofRequest(
            pairingId: "pair_001",
            requestId: "req_001",
            address: Self.historicalExchangeAddress,
            proofB64: Self.historicalExchangeProofB64
        )
        let encoded = try JSONEncoder().encode(req)
        let dict = try JSONSerialization.jsonObject(with: encoded, options: []) as? [String: Any]
        XCTAssertEqual(Set(dict.map { Array($0.keys) } ?? []), Set(["protocol", "pairing_id", "request_id", "address", "sig_scheme", "proof_b64"]))
        XCTAssertEqual(dict?["protocol"] as? String, "sentinel-wallet-link/v1")
        XCTAssertEqual(dict?["sig_scheme"] as? String, "bip322-simple-p2wpkh-v0")
        XCTAssertEqual(dict?["proof_b64"] as? String, Self.historicalExchangeProofB64)
        XCTAssertNil(dict?["proof_base64"])

        // Valid historical witnesses pass strict canonical padded base64 + 2-item P2WPKH witness check
        _ = try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64(Self.historicalExchangeProofB64)
        _ = try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64(Self.historicalWalletProofB64)

        // Malformed / unpadded / truncated base64 rejected
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64("not-valid-b64!"))
        XCTAssertThrowsError(try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64(String(Self.historicalWalletProofB64.dropLast(1))))
    }

    func testCheckpointRejectsGenesisHeightAndFallbackLabels() throws {
        // Height 0 (genesis-only) rejected
        XCTAssertThrowsError(try WalletLinkChainCheckpoint(checkpointHeight: 0, chainInstanceId: Self.sampleCheckpointHash))
        // Negative height rejected
        XCTAssertThrowsError(try WalletLinkChainCheckpoint(checkpointHeight: -1, chainInstanceId: Self.sampleCheckpointHash))
        // Shared regtest genesis hash explicitly rejected even at height > 0
        XCTAssertFalse(WalletLinkConstants.isValidChainInstanceId(WalletLinkConstants.canonicalRegtestGenesisHash))
        XCTAssertThrowsError(try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: WalletLinkConstants.canonicalRegtestGenesisHash))
        // Fallback label rejected
        XCTAssertThrowsError(try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: "btcb2-regtest-local"))
        // Genesis-prefixed string rejected
        XCTAssertThrowsError(try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: "btcb2-regtest-genesis-0f9188f13cb7b2c7"))
        // Uppercase hex rejected (must be 64 lowercase hex)
        XCTAssertThrowsError(try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: Self.sampleCheckpointHash.uppercased()))
        // Valid positive-height 64-lowercase-hex checkpoint accepted
        let cp = try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: Self.sampleCheckpointHash)
        XCTAssertEqual(cp.checkpointHeight, 1)
        XCTAssertEqual(cp.chainInstanceId, Self.sampleCheckpointHash)
    }

    func testChallengeValidationRejectsWrongChainNetworkInstanceOriginAddressAccountAndExpiry() throws {
        let now: Int64 = 1_765_000_000_000
        let valid = makeSampleChallenge()
        try valid.validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02rw_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: Self.sampleCheckpointHash,
            expectedAccountRef: "acct_regtest_001",
            nowMs: now
        )

        // Wrong chain
        XCTAssertThrowsError(try makeSampleChallenge(chainId: "BTC").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02rw_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: Self.sampleCheckpointHash,
            nowMs: now
        ))

        // Mainnet rejected in regtest prototype
        XCTAssertThrowsError(try makeSampleChallenge(network: "mainnet").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02rw_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: Self.sampleCheckpointHash,
            nowMs: now
        ))

        // Fallback label rejected as chain_instance_id
        XCTAssertThrowsError(try makeSampleChallenge(chainInstanceId: "btcb2-regtest-local").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02rw_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: "btcb2-regtest-local",
            nowMs: now
        ))

        // Expired
        XCTAssertThrowsError(try makeSampleChallenge(expiresAtMs: now - 1).validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02rw_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: Self.sampleCheckpointHash,
            nowMs: now
        ))

        // Non-ASCII identifier rejected
        XCTAssertThrowsError(try makeSampleChallenge(nonce: "nonce_🚀").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02rw_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: Self.sampleCheckpointHash,
            nowMs: now
        ))
    }

    func testActivationOnlyURLRejectsSecretsQueriesAndPaths() throws {
        try WalletLinkActivationURL.validateActivationOnly(URL(string: "sentinelwallet://wallet-link")!)
        XCTAssertThrowsError(try WalletLinkActivationURL.validateActivationOnly(URL(string: "sentinelwallet://wallet-link?token=secret")!))
        XCTAssertThrowsError(try WalletLinkActivationURL.validateActivationOnly(URL(string: "sentinelwallet://wallet-link/sign-tx")!))
        XCTAssertThrowsError(try WalletLinkActivationURL.validateActivationOnly(URL(string: "sentinelwallet://wallet-link#payload")!))
        XCTAssertThrowsError(try WalletLinkActivationURL.validateActivationOnly(URL(string: "https://exchange.sentineldefensetechnologies.co.za")!))
    }

    func testClientOriginAllowlistAndInsecureTransportRejection() async throws {
        XCTAssertThrowsError(try WalletLinkClient(trustedOrigins: ["http://exchange.example.com"]))
        XCTAssertThrowsError(try WalletLinkClient(trustedOrigins: ["http://127.0.0.1:18195"]))
        let client = try WalletLinkClient(trustedOrigins: ["https://exchange.sentineldefensetechnologies.co.za"])

        // Fallback chain_instance_id rejected before network call
        do {
            _ = try await client.startPairing(
                origin: "https://exchange.sentineldefensetechnologies.co.za",
                request: WalletLinkStartRequest(
                    chainInstanceId: "btcb2-regtest-local",
                    walletAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"
                )
            )
            XCTFail("Expected chainInstanceMismatch rejection")
        } catch let err as WalletLinkError {
            guard case .chainInstanceMismatch = err else {
                return XCTFail("Expected chainInstanceMismatch, got \(err)")
            }
        }

        do {
            _ = try await client.startPairing(
                origin: "https://evil.example.com",
                request: WalletLinkStartRequest(
                    chainInstanceId: Self.sampleCheckpointHash,
                    walletAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"
                )
            )
            XCTFail("Expected untrustedOrigin rejection")
        } catch let err as WalletLinkError {
            guard case .untrustedOrigin = err else {
                return XCTFail("Expected untrustedOrigin, got \(err)")
            }
        }
    }

    func testPairingStoreOwnerIsolationPermissionsCredentialSeparationAndUnilateralRevocation() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("wallet-link-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = try WalletLinkPairingStore(storageDirectory: tmpDir)
        let record = WalletLinkPairingRecord(
            pairingId: "pair_001",
            ownerUsername: "alice",
            walletName: "alice_regtest",
            exchangeOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            chainInstanceId: Self.sampleCheckpointHash,
            address: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            verificationCode: "AB12-CD34",
            expiresAtMs: 1_893_456_000_000,
            createdAtMs: 1_765_000_000_000
        )
        let secretToken = "high_entropy_device_secret_xyz"
        try store.saveRecord(record, deviceCredential: secretToken)

        // Verify device credential is NOT stored in metadata JSON and files are 0600
        let metadataJSON = try String(contentsOf: tmpDir.appendingPathComponent("wallet_link_pairings.json"), encoding: .utf8)
        XCTAssertFalse(metadataJSON.contains(secretToken), "Device credential must never appear in pairing metadata JSON")
        var st = stat()
        XCTAssertEqual(stat(tmpDir.appendingPathComponent("wallet_link_pairings.json").path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
        XCTAssertEqual(stat(tmpDir.appendingPathComponent("wallet_link_credentials.vault").path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)

        // Cross-operator access rejected
        XCTAssertThrowsError(try store.record(pairingId: "pair_001", ownerUsername: "bob", walletName: "alice_regtest"))

        // Replay protection atomic
        XCTAssertTrue(try store.consumeChallengeIfFresh(pairingId: "pair_001", requestId: "req_1", nonce: "n1"))
        XCTAssertFalse(try store.consumeChallengeIfFresh(pairingId: "pair_001", requestId: "req_1", nonce: "n1"))

        // Unilateral revocation deletes credential while preserving immutable binding record
        let revoked = try store.revokeLocally(pairingId: "pair_001", ownerUsername: "alice", walletName: "alice_regtest")
        XCTAssertEqual(revoked.state, .revoked)
        XCTAssertEqual(revoked.verificationStatus, .unverifiedNoTrading)
        XCTAssertEqual(revoked.address, record.address)
        XCTAssertNil(try store.credentialVault.loadCredential(forPairingId: "pair_001"))
    }

    private struct MockProofAuthorizer: WalletOwnershipProofAuthorizer {
        let handler: @Sendable (OwnershipProofConsent) async throws -> Bool
        init(result: Result<Bool, Error>) {
            self.handler = { _ in try result.get() }
        }
        init(handler: @escaping @Sendable (OwnershipProofConsent) async throws -> Bool) {
            self.handler = handler
        }
        func authorizeOwnershipProof(consent: OwnershipProofConsent) async throws -> Bool {
            try await handler(consent)
        }
    }

    private struct MockSessionProvider: LocalOperatorSessionProvider {
        let session: @Sendable () -> WalletAuthCapability?
        func currentActiveSession() async -> WalletAuthCapability? { session() }
    }

    func testOwnershipProofEnforcesRequestBoundConsentRealAuthZeroRPCSideEffectsAndReplayGuard() async throws {
        final class SpyRPCProtocol: URLProtocol {
            nonisolated(unsafe) static var recordedMethods: [String] = []
            nonisolated(unsafe) static var checkpointHash: String = ""
            nonisolated(unsafe) static var cannedProofBase64: String = ""
            nonisolated(unsafe) static var failWalletLock: Bool = false
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let bodyData: Data
                if let b = request.httpBody {
                    bodyData = b
                } else if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    var acc = Data()
                    while stream.hasBytesAvailable {
                        let n = stream.read(&buf, maxLength: buf.count)
                        if n <= 0 { break }
                        acc.append(buf, count: n)
                    }
                    bodyData = acc
                } else {
                    bodyData = Data()
                }
                let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                let method = json["method"] as? String ?? "unknown"
                let params = json["params"] as? [Any] ?? []
                Self.recordedMethods.append(method)

                let resultObj: Any
                switch method {
                case "getblockchaininfo":
                    resultObj = ["chain": "regtest", "blocks": 105, "headers": 105, "bestblockhash": Self.checkpointHash, "verificationprogress": 1.0, "initialblockdownload": false, "pruned": false]
                case "getblockhash":
                    let h = params.first as? Int ?? 0
                    resultObj = (h == 0) ? WalletLinkConstants.canonicalRegtestGenesisHash : Self.checkpointHash
                case "getaddressinfo":
                    resultObj = ["address": params.first as? String ?? "", "ismine": true, "iswitness": true, "witness_version": 0]
                case "walletpassphrase":
                    resultObj = NSNull()
                case "walletlock":
                    if Self.failWalletLock {
                        let errPayload = try! JSONSerialization.data(withJSONObject: [
                            "result": NSNull(),
                            "error": ["code": -13, "message": "Simulated relock RPC failure"],
                            "id": json["id"] ?? 1
                        ])
                        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                        client?.urlProtocol(self, didLoad: errPayload)
                        client?.urlProtocolDidFinishLoading(self)
                        return
                    }
                    resultObj = NSNull()
                case "signmessage":
                    resultObj = Self.cannedProofBase64
                case "verifymessage":
                    resultObj = true
                default:
                    resultObj = NSNull()
                }
                let payload = try! JSONSerialization.data(withJSONObject: ["result": resultObj, "error": NSNull(), "id": json["id"] ?? 1])
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: payload)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SpyRPCProtocol.self]
        let session = URLSession(configuration: cfg)
        let rpc = BitcoinRPCClient(host: "127.0.0.1", port: 28999, user: "u", password: "p", urlSession: session, isBroadcastRestricted: true)
        XCTAssertTrue(rpc.isBroadcastRestricted)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("int04tw-consent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = try WalletLinkPairingStore(storageDirectory: tmpDir)
        let origin = "https://exchange.sentineldefensetechnologies.co.za"
        let pairingId = "pair_int04tw_001"
        let addr = "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"
        let nowMs: Int64 = 1_765_000_000_000
        let expiresAtMs: Int64 = nowMs + 120_000
        let sessionId = UUID()
        let sessionExpiresAtMs: Int64 = nowMs + 300_000
        let activeSession = WalletAuthCapability(id: sessionId, username: "alice", expiresAt: Date(timeIntervalSince1970: Double(sessionExpiresAtMs) / 1000.0))
        let validSessionProvider = MockSessionProvider { activeSession }
        let checkpoint = try WalletLinkChainCheckpoint(checkpointHeight: 101, chainInstanceId: Self.sampleCheckpointHash)
        SpyRPCProtocol.checkpointHash = Self.sampleCheckpointHash
        SpyRPCProtocol.cannedProofBase64 = Self.historicalExchangeProofB64
        SpyRPCProtocol.failWalletLock = false

        try store.saveRecord(WalletLinkPairingRecord(
            pairingId: pairingId,
            ownerUsername: "alice",
            walletName: "test_wallet",
            exchangeOrigin: origin,
            accountRef: "acct_001",
            chainInstanceId: Self.sampleCheckpointHash,
            address: addr,
            verificationCode: "AB12-CD34",
            state: .browserApproved,
            expiresAtMs: expiresAtMs,
            createdAtMs: nowMs - 1_000
        ))

        let challenge = makeSampleChallenge(
            origin: origin,
            pairingId: pairingId,
            requestId: "req_int04tw_001",
            accountRef: "acct_001",
            chainInstanceId: Self.sampleCheckpointHash,
            walletAddress: addr,
            nonce: "nonce_int04tw_001",
            expiresAtMs: expiresAtMs
        )
        let exactMessage = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: challenge)
        let validConsent = OwnershipProofConsent(
            sessionId: sessionId,
            pairingId: pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce,
            address: addr,
            expectedOrigin: origin,
            ownerUsername: "alice",
            walletName: "test_wallet",
            canonicalSigningMessage: exactMessage,
            approvedAtMs: nowMs - 500,
            expiresAtMs: expiresAtMs,
            operatorConfirmedNonSpending: true
        )

        // 1. Denied local operator auth -> fails closed with ZERO RPC/unlock/sign side effects
        SpyRPCProtocol.recordedMethods = []
        let deniedService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: checkpoint,
            authorizer: MockProofAuthorizer(result: .success(false)),
            sessionProvider: validSessionProvider,
            clock: { nowMs }
        )
        do {
            _ = try await deniedService.generateNonSpendingOwnershipProof(
                challenge: challenge,
                consent: validConsent,
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: "test_wallet",
                ownerUsername: "alice",
                walletPassphrase: "pass",
                pairingStore: store
            )
            XCTFail("Expected denied operator auth to throw")
        } catch let err as WalletLinkError {
            guard case .unauthenticated = err else { return XCTFail("Expected unauthenticated, got \(err)") }
        }
        XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty, "Denied auth must produce ZERO RPC/unlock/sign calls")

        // 2. Canceled/throwing OS auth -> fails closed with ZERO RPC/unlock/sign side effects
        let canceledService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: checkpoint,
            authorizer: MockProofAuthorizer(result: .failure(KeychainError.userPresenceCanceled)),
            sessionProvider: validSessionProvider,
            clock: { nowMs }
        )
        do {
            _ = try await canceledService.generateNonSpendingOwnershipProof(
                challenge: challenge,
                consent: validConsent,
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: "test_wallet",
                ownerUsername: "alice",
                walletPassphrase: "pass",
                pairingStore: store
            )
            XCTFail("Expected canceled auth to throw")
        } catch let err as WalletLinkError {
            guard case .unauthenticated = err else { return XCTFail("Expected unauthenticated, got \(err)") }
        }
        XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty, "Canceled auth must produce ZERO RPC/unlock/sign calls")

        // 3. Stale/expired consent, mismatched session/request/origin/message, or unconfirmed non-spending -> ZERO RPC side effects
        let allowService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: checkpoint,
            authorizer: MockProofAuthorizer(result: .success(true)),
            sessionProvider: validSessionProvider,
            clock: { nowMs }
        )
        let badConsents: [OwnershipProofConsent] = [
            OwnershipProofConsent(sessionId: UUID(), pairingId: pairingId, requestId: challenge.requestId, nonce: challenge.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: exactMessage, approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true), // mismatched session
            OwnershipProofConsent(sessionId: sessionId, pairingId: pairingId, requestId: challenge.requestId, nonce: challenge.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: exactMessage, approvedAtMs: nowMs - 500, expiresAtMs: nowMs - 1, operatorConfirmedNonSpending: true), // stale
            OwnershipProofConsent(sessionId: sessionId, pairingId: pairingId, requestId: "req_other", nonce: challenge.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: exactMessage, approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true), // mismatched request
            OwnershipProofConsent(sessionId: sessionId, pairingId: pairingId, requestId: challenge.requestId, nonce: challenge.nonce, address: addr, expectedOrigin: "https://evil.example", ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: exactMessage, approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true), // mismatched origin
            OwnershipProofConsent(sessionId: sessionId, pairingId: pairingId, requestId: challenge.requestId, nonce: challenge.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: exactMessage + " ", approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true), // mismatched message
            OwnershipProofConsent(sessionId: sessionId, pairingId: pairingId, requestId: challenge.requestId, nonce: challenge.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: exactMessage, approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: false) // unconfirmed
        ]
        for badConsent in badConsents {
            SpyRPCProtocol.recordedMethods = []
            do {
                _ = try await allowService.generateNonSpendingOwnershipProof(
                    challenge: challenge,
                    consent: badConsent,
                    expectedOrigin: origin,
                    expectedPairingId: pairingId,
                    walletName: "test_wallet",
                    ownerUsername: "alice",
                    walletPassphrase: "pass",
                    pairingStore: store
                )
                XCTFail("Expected invalid/stale/mismatched consent to fail closed")
            } catch is WalletLinkError {
                XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty, "Invalid consent must produce ZERO RPC/unlock/sign calls")
            }
        }

        // 3b. Expired active operator session -> ZERO RPC side effects
        let expiredSessionService = WalletOwnershipProofService(rpcClient: rpc, checkpoint: checkpoint, authorizer: MockProofAuthorizer(result: .success(true)), sessionProvider: MockSessionProvider { WalletAuthCapability(id: sessionId, username: "alice", expiresAt: Date(timeIntervalSince1970: Double(nowMs - 1) / 1000.0)) }, clock: { nowMs })
        SpyRPCProtocol.recordedMethods = []
        do {
            _ = try await expiredSessionService.generateNonSpendingOwnershipProof(
                challenge: challenge,
                consent: validConsent,
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: "test_wallet",
                ownerUsername: "alice",
                walletPassphrase: "pass",
                pairingStore: store
            )
            XCTFail("Expected expired session to fail closed")
        } catch let err as WalletLinkError {
            guard case .unauthenticated = err else { return XCTFail("Expected unauthenticated, got \(err)") }
        }
        XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty)

        // 3c. Ineligible pairing states (.pending and .verified) -> ZERO RPC side effects
        for ineligibleState in [WalletLinkState.pending, .verified] {
            let pid = "pair_ineligible_\(ineligibleState.rawValue)"
            try store.saveRecord(WalletLinkPairingRecord(
                pairingId: pid, ownerUsername: "alice", walletName: "test_wallet",
                exchangeOrigin: origin, accountRef: "acct_001", chainInstanceId: Self.sampleCheckpointHash,
                address: addr, verificationCode: "AB12-CD34", state: ineligibleState,
                expiresAtMs: expiresAtMs, createdAtMs: nowMs - 1_000
            ))
            let inelChallenge = makeSampleChallenge(
                origin: origin, pairingId: pid, requestId: "req_\(pid)", accountRef: "acct_001",
                chainInstanceId: Self.sampleCheckpointHash, walletAddress: addr, nonce: "nonce_\(pid)", expiresAtMs: expiresAtMs
            )
            let inelMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: inelChallenge)
            let inelConsent = OwnershipProofConsent(
                sessionId: sessionId, pairingId: pid, requestId: inelChallenge.requestId, nonce: inelChallenge.nonce,
                address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet",
                canonicalSigningMessage: inelMsg, approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true
            )
            SpyRPCProtocol.recordedMethods = []
            do {
                _ = try await allowService.generateNonSpendingOwnershipProof(
                    challenge: inelChallenge, consent: inelConsent,
                    expectedOrigin: origin, expectedPairingId: pid,
                    walletName: "test_wallet", ownerUsername: "alice",
                    walletPassphrase: "pass", pairingStore: store
                )
                XCTFail("Expected state \(ineligibleState) to be rejected")
            } catch let err as WalletLinkError {
                guard case .staleAuthorityRejected = err else { return XCTFail("Expected staleAuthorityRejected, got \(err)") }
            }
            XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty)
        }

        // 3d. RACE: Consent/challenge expires DURING awaited operator prompt -> fails closed with ZERO RPC/unlock/sign!
        final class MutableClock: @unchecked Sendable { var now: Int64; init(_ n: Int64) { self.now = n } }
        let raceClock = MutableClock(nowMs)
        let expireDuringPromptService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: checkpoint,
            authorizer: MockProofAuthorizer { _ in
                raceClock.now = expiresAtMs + 1 // advance past expiry while operator is in OS prompt
                return true
            },
            sessionProvider: validSessionProvider,
            clock: { raceClock.now }
        )
        SpyRPCProtocol.recordedMethods = []
        do {
            _ = try await expireDuringPromptService.generateNonSpendingOwnershipProof(
                challenge: challenge, consent: validConsent,
                expectedOrigin: origin, expectedPairingId: pairingId,
                walletName: "test_wallet", ownerUsername: "alice",
                walletPassphrase: "pass", pairingStore: store
            )
            XCTFail("Expected post-prompt expiry race to fail closed")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .challengeExpired)
        }
        XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty, "Post-prompt expiry must produce ZERO RPC/unlock/sign calls")

        // 3e. RACE: Pairing revoked CONCURRENTLY during awaited operator prompt -> fails closed with ZERO RPC/unlock/sign!
        let revokePid = "pair_revoke_during_prompt"
        try store.saveRecord(WalletLinkPairingRecord(
            pairingId: revokePid, ownerUsername: "alice", walletName: "test_wallet",
            exchangeOrigin: origin, accountRef: "acct_001", chainInstanceId: Self.sampleCheckpointHash,
            address: addr, verificationCode: "AB12-CD34", state: .browserApproved,
            expiresAtMs: expiresAtMs, createdAtMs: nowMs - 1_000
        ))
        let revokeChallenge = makeSampleChallenge(
            origin: origin, pairingId: revokePid, requestId: "req_revoke_prompt", accountRef: "acct_001",
            chainInstanceId: Self.sampleCheckpointHash, walletAddress: addr, nonce: "nonce_revoke_prompt", expiresAtMs: expiresAtMs
        )
        let revokeMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: revokeChallenge)
        let revokeConsent = OwnershipProofConsent(
            sessionId: sessionId, pairingId: revokePid, requestId: revokeChallenge.requestId, nonce: revokeChallenge.nonce,
            address: addr, expectedOrigin: origin, ownerUsername: "alice", walletName: "test_wallet",
            canonicalSigningMessage: revokeMsg, approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true
        )
        let revokeDuringPromptService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: checkpoint,
            authorizer: MockProofAuthorizer { _ in
                _ = try store.revokeLocally(pairingId: revokePid, ownerUsername: "alice", walletName: "test_wallet")
                return true
            },
            sessionProvider: validSessionProvider,
            clock: { nowMs }
        )
        SpyRPCProtocol.recordedMethods = []
        do {
            _ = try await revokeDuringPromptService.generateNonSpendingOwnershipProof(
                challenge: revokeChallenge, consent: revokeConsent,
                expectedOrigin: origin, expectedPairingId: revokePid,
                walletName: "test_wallet", ownerUsername: "alice",
                walletPassphrase: "pass", pairingStore: store
            )
            XCTFail("Expected concurrent revocation during prompt to fail closed")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .pairingRevoked(revokePid))
        }
        XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty, "Concurrent revoke must produce ZERO RPC/unlock/sign calls")

        // 3f. Relock failure fails closed (NEVER returns qualified artifact when walletlock fails!)
        let relockChallenge = makeSampleChallenge(
            origin: origin, pairingId: pairingId, requestId: "req_int04uw_relock",
            accountRef: "acct_001", chainInstanceId: Self.sampleCheckpointHash,
            walletAddress: addr, nonce: "nonce_int04uw_relock", expiresAtMs: expiresAtMs
        )
        let relockMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: relockChallenge)
        let relockConsent = OwnershipProofConsent(
            sessionId: sessionId, pairingId: pairingId, requestId: relockChallenge.requestId,
            nonce: relockChallenge.nonce, address: addr, expectedOrigin: origin,
            ownerUsername: "alice", walletName: "test_wallet", canonicalSigningMessage: relockMsg,
            approvedAtMs: nowMs - 500, expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true
        )
        SpyRPCProtocol.recordedMethods = []
        SpyRPCProtocol.failWalletLock = true
        do {
            _ = try await allowService.generateNonSpendingOwnershipProof(
                challenge: relockChallenge, consent: relockConsent,
                expectedOrigin: origin, expectedPairingId: pairingId,
                walletName: "test_wallet", ownerUsername: "alice",
                walletPassphrase: "pass", pairingStore: store
            )
            XCTFail("Expected walletlock failure to fail closed without returning proof artifact")
        } catch let err as WalletLinkError {
            guard case .walletRelockFailed = err else { return XCTFail("Expected walletRelockFailed, got \(err)") }
        }
        SpyRPCProtocol.failWalletLock = false

        // 4. Valid fixture path with spy RPC -> exact call sequence including walletlock relock, no actual signing
        SpyRPCProtocol.recordedMethods = []
        let artifact = try await allowService.generateNonSpendingOwnershipProof(
            challenge: challenge,
            consent: validConsent,
            expectedOrigin: origin,
            expectedPairingId: pairingId,
            walletName: "test_wallet",
            ownerUsername: "alice",
            walletPassphrase: "pass",
            pairingStore: store
        )
        XCTAssertEqual(artifact.verificationStatus, .unverifiedNoTrading)
        XCTAssertEqual(SpyRPCProtocol.recordedMethods, [
            "getblockchaininfo", "getblockhash", "getblockhash", "getaddressinfo",
            "walletpassphrase", "signmessage", "walletlock", "verifymessage"
        ])

        // 5. Replay of same challenge -> rejected fail-closed with ZERO RPC/unlock/sign side effects
        SpyRPCProtocol.recordedMethods = []
        do {
            _ = try await allowService.generateNonSpendingOwnershipProof(
                challenge: challenge,
                consent: validConsent,
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: "test_wallet",
                ownerUsername: "alice",
                walletPassphrase: "pass",
                pairingStore: store
            )
            XCTFail("Expected replay to be rejected")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .replayedRequest("req_int04tw_001"))
        }
        XCTAssertTrue(SpyRPCProtocol.recordedMethods.isEmpty, "Replayed request must produce ZERO RPC/unlock/sign calls")
    }

    func testPinnedKnotsRegtestHistoricalCrossVerifyCheckpointAnchorAndINT02RProofEndToEnd() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let binDir = repoRoot.appendingPathComponent(".cache/bitcoin-29.4.3.knots20260508/bin")
        let bitcoind = binDir.appendingPathComponent("bitcoind")
        let bitcoinCli = binDir.appendingPathComponent("bitcoin-cli")
        guard FileManager.default.isExecutableFile(atPath: bitcoind.path) else {
            throw XCTSkip("Pinned Knots binary not cached locally at \(bitcoind.path)")
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("int02rw-regtest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let rpcPort = Int.random(in: 28500...29500)
        let rpcUser = "int02rwuser"
        let rpcPass = "int02rwpass_\(UUID().uuidString)"

        let proc = Process()
        proc.executableURL = bitcoind
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.arguments = [
            "-regtest",
            "-datadir=\(tmpDir.path)",
            "-server=1",
            "-rpcbind=127.0.0.1",
            "-rpcallowip=127.0.0.1",
            "-rpcport=\(rpcPort)",
            "-rpcuser=\(rpcUser)",
            "-rpcpassword=\(rpcPass)",
            "-listen=0",
            "-noconnect",
            "-fallbackfee=0.0001",
            "-printtoconsole=0"
        ]
        try proc.run()
        defer {
            let stop = Process()
            stop.executableURL = bitcoinCli
            stop.standardOutput = FileHandle.nullDevice
            stop.standardError = FileHandle.nullDevice
            stop.arguments = ["-regtest", "-datadir=\(tmpDir.path)", "-rpcport=\(rpcPort)", "-rpcuser=\(rpcUser)", "-rpcpassword=\(rpcPass)", "stop"]
            try? stop.run()
            stop.waitUntilExit()
            let deadline = Date().addingTimeInterval(5.0)
            while proc.isRunning && Date() < deadline {
                usleep(100_000)
            }
            if proc.isRunning {
                proc.terminate()
            }
            proc.waitUntilExit()
            try? FileManager.default.removeItem(at: tmpDir)
        }

        // Preserve default isBroadcastRestricted == true throughout!
        let rpc = BitcoinRPCClient(host: "127.0.0.1", port: rpcPort, user: rpcUser, password: rpcPass, isBroadcastRestricted: true)
        XCTAssertTrue(rpc.isBroadcastRestricted)

        var ready = false
        for _ in 0..<40 {
            if (try? await rpc.getBlockchainInfo()) != nil {
                ready = true
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(ready, "Isolated regtest Knots daemon failed to start")

        // 1. Cross-verify BOTH historical vectors unchanged at the cryptographic layer
        let histExchOK = try await rpc.verifyMessage(
            address: Self.historicalExchangeAddress,
            signature: Self.historicalExchangeProofB64,
            message: Self.historicalExchangeMessage
        )
        XCTAssertTrue(histExchOK, "Exchange INT-02E historical vector must verify true on pinned Knots 29.4.3")
        let histExchTamper = try await rpc.verifyMessage(
            address: Self.historicalExchangeAddress,
            signature: Self.historicalExchangeProofB64,
            message: Self.historicalExchangeMessage + " "
        )
        XCTAssertFalse(histExchTamper)

        let histWalletOK = try await rpc.verifyMessage(
            address: Self.historicalWalletAddress,
            signature: Self.historicalWalletProofB64,
            message: Self.historicalWalletMessage
        )
        XCTAssertTrue(histWalletOK, "Wallet INT-02W historical vector must verify true on pinned Knots 29.4.3")
        let histWalletTamper = try await rpc.verifyMessage(
            address: Self.historicalWalletAddress,
            signature: Self.historicalWalletProofB64,
            message: Self.historicalWalletMessage + " "
        )
        XCTAssertFalse(histWalletTamper)

        // 2. Create isolated encrypted descriptor wallet & mine positive-height checkpoint (height = 1)
        let walletName = "int02rw_test_wallet"
        let walletPass = "int02rw-wallet-passphrase-123"
        _ = try await rpc.createWallet(name: walletName, passphrase: walletPass, descriptors: true, loadOnStartup: false)
        let addr = try await rpc.getNewAddress(label: "int02rw", addressType: "bech32", walletName: walletName)

        let mine = Process()
        mine.executableURL = bitcoinCli
        mine.standardOutput = FileHandle.nullDevice
        mine.standardError = FileHandle.nullDevice
        mine.arguments = ["-regtest", "-datadir=\(tmpDir.path)", "-rpcport=\(rpcPort)", "-rpcuser=\(rpcUser)", "-rpcpassword=\(rpcPass)", "generatetoaddress", "1", addr]
        try mine.run()
        mine.waitUntilExit()
        XCTAssertEqual(mine.terminationStatus, 0)

        let block1Hash = try await rpc.getBlockHash(height: 1).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let checkpoint = try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: block1Hash)

        // Negative: mismatched checkpoint block hash fails closed
        let wrongCheckpoint = try WalletLinkChainCheckpoint(checkpointHeight: 1, chainInstanceId: Self.sampleCheckpointHash)
        let wrongService = WalletOwnershipProofService(rpcClient: rpc, checkpoint: wrongCheckpoint)
        do {
            try await wrongService.verifyNodeChainAndInstanceAnchor()
            XCTFail("Expected wrong checkpoint hash to fail closed")
        } catch let err as WalletLinkError {
            guard case .chainInstanceMismatch = err else {
                return XCTFail("Expected chainInstanceMismatch, got \(err)")
            }
        }

        // 3. Generate authentic INT-02R proof bound to real positive-height checkpoint
        let store = try WalletLinkPairingStore(storageDirectory: tmpDir.appendingPathComponent("link_store"))
        let origin = "https://exchange.sentineldefensetechnologies.co.za"
        let pairingId = "pair_regtest_001"
        try store.saveRecord(WalletLinkPairingRecord(
            pairingId: pairingId,
            ownerUsername: "alice",
            walletName: walletName,
            exchangeOrigin: origin,
            accountRef: "acct_regtest_001",
            chainInstanceId: block1Hash,
            address: addr,
            verificationCode: "ZX98-CV76",
            state: .browserApproved,
            expiresAtMs: 1_893_456_000_000,
            createdAtMs: 1_765_000_000_000
        ))

        let challenge = makeSampleChallenge(
            origin: origin,
            pairingId: pairingId,
            requestId: "req_regtest_001",
            accountRef: "acct_regtest_001",
            chainInstanceId: block1Hash,
            walletAddress: addr,
            nonce: "nonce_regtest_001",
            expiresAtMs: 1_893_456_000_000
        )

        let regtestSessionId = UUID()
        let proofService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: checkpoint,
            authorizer: MockProofAuthorizer(result: .success(true)),
            sessionProvider: MockSessionProvider { WalletAuthCapability(id: regtestSessionId, username: "alice", expiresAt: Date(timeIntervalSince1970: 1_893_456_000.0)) },
            clock: { 1_765_000_000_000 }
        )
        let regtestMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: challenge)
        let regtestConsent = OwnershipProofConsent(
            sessionId: regtestSessionId,
            pairingId: pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce,
            address: addr,
            expectedOrigin: origin,
            ownerUsername: "alice",
            walletName: walletName,
            canonicalSigningMessage: regtestMsg,
            approvedAtMs: 1_765_000_000_000,
            expiresAtMs: 1_893_456_000_000,
            operatorConfirmedNonSpending: true
        )

        // Negative: mismatched server signing_message fails closed before consuming nonce or unlocking
        do {
            _ = try await proofService.generateNonSpendingOwnershipProof(
                challenge: challenge,
                consent: regtestConsent,
                serverSigningMessage: "sentinel-wallet-link/v1:address.prove\n{\"tampered\":true}",
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: walletName,
                ownerUsername: "alice",
                walletPassphrase: walletPass,
                pairingStore: store
            )
            XCTFail("Expected signingMessageMismatch rejection")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .signingMessageMismatch)
        }

        let artifact = try await proofService.generateNonSpendingOwnershipProof(
            challenge: challenge,
            consent: regtestConsent,
            expectedOrigin: origin,
            expectedPairingId: pairingId,
            walletName: walletName,
            ownerUsername: "alice",
            walletPassphrase: walletPass,
            pairingStore: store
        )

        XCTAssertTrue(artifact.verifiedByLocalNode)
        XCTAssertEqual(artifact.sigScheme, "bip322-simple-p2wpkh-v0")
        XCTAssertEqual(artifact.verificationStatus, .unverifiedNoTrading, "Must stay UNVERIFIED/NO_TRADING until architect ratifies proof profile")
        XCTAssertTrue(rpc.isBroadcastRestricted, "Broadcast restriction must remain untouched")

        // Verify wallet relocked after signing (unlocked_until == 0)
        let wInfo = try await rpc.getWalletInfo(walletName: walletName)
        XCTAssertEqual(wInfo.unlocked_until ?? 0, 0, "Wallet must be relocked after ownership proof signing")

        // Negative: tampered message rejected by Knots verifymessage
        let tamperValid = try await rpc.verifyMessage(address: addr, signature: artifact.proofBase64, message: artifact.domainSeparatedMessage + " ")
        XCTAssertFalse(tamperValid)

        // Negative: replay of same challenge rejected atomically
        do {
            _ = try await proofService.generateNonSpendingOwnershipProof(
                challenge: challenge,
                consent: regtestConsent,
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: walletName,
                ownerUsername: "alice",
                walletPassphrase: walletPass,
                pairingStore: store
            )
            XCTFail("Expected replay rejection")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .replayedRequest("req_regtest_001"))
        }
    }

    func testClientRejectsRedirectsOversizedTTLMismatchedSigningMessageStaleAuthorityAndHandlesOffline() async throws {
        final class StubURLProtocol: URLProtocol {
            nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                guard let handler = Self.handler else { return }
                do {
                    let (resp, data) = try handler(request)
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let origin = "https://exchange.sentineldefensetechnologies.co.za"
        let client = try WalletLinkClient(trustedOrigins: [origin], urlSession: session)

        // 1. Redirect rejected fail-closed
        StubURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 302, httpVersion: nil, headerFields: ["Location": "https://evil.example.com"])!
            return (resp, Data())
        }
        do {
            _ = try await client.startPairing(
                origin: origin,
                request: WalletLinkStartRequest(chainInstanceId: Self.sampleCheckpointHash, walletAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"),
                nowMs: 1_765_000_000_000
            )
            XCTFail("Expected redirectRejected")
        } catch let err as WalletLinkError {
            guard case .redirectRejected = err else { return XCTFail("Expected redirectRejected, got \(err)") }
        }

        // 2. Oversized pending TTL (>300s) rejected fail-closed
        StubURLProtocol.handler = { req in
            let payload = """
            {"protocol":"sentinel-wallet-link/v1","pairing_id":"p1","device_credential":"cred_secret_123","verification_code":"1234-5678","expires_at_ms":1765000400000,"verification_origin":"\(origin)","chain_id":"BTCB2","network":"regtest","chain_instance_id":"\(Self.sampleCheckpointHash)","status":"pending"}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        do {
            _ = try await client.startPairing(
                origin: origin,
                request: WalletLinkStartRequest(chainInstanceId: Self.sampleCheckpointHash, walletAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"),
                nowMs: 1_765_000_000_000
            )
            XCTFail("Expected pendingTTLExceeded")
        } catch let err as WalletLinkError {
            guard case .pendingTTLExceeded = err else { return XCTFail("Expected pendingTTLExceeded, got \(err)") }
        }

        // 3. Status sends protocol + Authorization: Bearer <cred> (no URL token) and decodes exact Exchange response shape (`status`, not `state`)
        var capturedAuthHeader: String?
        var capturedQuery: String?
        var capturedStatusBody: [String: Any]?
        StubURLProtocol.handler = { req in
            capturedAuthHeader = req.value(forHTTPHeaderField: "Authorization")
            capturedQuery = req.url?.query
            if let bodyData = req.httpBody ?? req.httpBodyStream.map({ stream in
                stream.open()
                defer { stream.close() }
                var d = Data()
                var buf = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buf, maxLength: buf.count)
                    if n > 0 { d.append(buf, count: n) } else { break }
                }
                return d
            }) {
                capturedStatusBody = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            }
            let payload = """
            {"protocol":"sentinel-wallet-link/v1","pairing_id":"p1","status":"pending","trading_enabled":false,"proof_profile_ratified":false,"challenge":null,"signing_message":null}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        let status = try await client.pollStatus(origin: origin, pairingId: "p1", deviceCredential: "cred_secret_123")
        XCTAssertEqual(status.status, .pending)
        XCTAssertFalse(status.tradingEnabled)
        XCTAssertFalse(status.proofProfileRatified)
        XCTAssertEqual(capturedAuthHeader, "Bearer cred_secret_123")
        XCTAssertNil(capturedQuery)
        XCTAssertEqual(capturedStatusBody?["protocol"] as? String, "sentinel-wallet-link/v1")
        XCTAssertEqual(capturedStatusBody?["pairing_id"] as? String, "p1")

        // 4. Nested duplicate key inside `challenge` rejected directly on ORIGINAL raw bytes (no JSONSerialization bypass)
        let challenge = makeSampleChallenge(pairingId: "p1")
        let challengeJSON = try WalletLinkCanonicalJSON.canonicalJSONString(for: challenge)
        let dupNestedChallengeJSON = challengeJSON.replacingOccurrences(
            of: "\"nonce\":\"nonce_001\"",
            with: "\"nonce\":\"nonce_001\",\"nonce\":\"evil_dup\""
        )
        StubURLProtocol.handler = { req in
            let payload = """
            {"protocol":"sentinel-wallet-link/v1","pairing_id":"p1","status":"browser_approved","trading_enabled":false,"proof_profile_ratified":false,"challenge":\(dupNestedChallengeJSON),"signing_message":null}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        do {
            _ = try await client.pollStatus(origin: origin, pairingId: "p1", deviceCredential: "cred_secret_123")
            XCTFail("Expected duplicateJSONKey rejection on nested raw challenge bytes")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .duplicateJSONKey("nonce"))
        }

        // 5. Mismatched server signing_message rejected fail-closed in pollStatus
        StubURLProtocol.handler = { req in
            let payload = """
            {"protocol":"sentinel-wallet-link/v1","pairing_id":"p1","status":"browser_approved","trading_enabled":false,"proof_profile_ratified":false,"challenge":\(challengeJSON),"signing_message":"sentinel-wallet-link/v1:address.prove\\n{\\"tampered\\":true}"}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        do {
            _ = try await client.pollStatus(origin: origin, pairingId: "p1", deviceCredential: "cred_secret_123")
            XCTFail("Expected signingMessageMismatch")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .signingMessageMismatch)
        }

        // 6. Premature / stale authority on proof response (verified=true or trading_enabled=true) rejected fail-closed
        StubURLProtocol.handler = { req in
            let payload = """
            {"pairing_id":"p1","request_id":"req_1","address":"\(Self.historicalExchangeAddress)","sig_scheme":"bip322-simple-p2wpkh-v0","proof_b64":"\(Self.historicalExchangeProofB64)","status":"revoked","trading_enabled":false,"verified":true,"gate_status":"UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE","detail":"stale"}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        do {
            _ = try await client.submitProof(
                origin: origin,
                request: WalletLinkProofRequest(
                    pairingId: "p1",
                    requestId: "req_1",
                    address: Self.historicalExchangeAddress,
                    proofB64: Self.historicalExchangeProofB64
                ),
                deviceCredential: "cred_secret_123"
            )
            XCTFail("Expected staleAuthorityRejected")
        } catch let err as WalletLinkError {
            guard case .staleAuthorityRejected = err else { return XCTFail("Expected staleAuthorityRejected, got \(err)") }
        }

        // 7. Valid gated Exchange proof response decodes cleanly and preserves UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE
        StubURLProtocol.handler = { req in
            let payload = """
            {"pairing_id":"p1","request_id":"req_1","address":"\(Self.historicalExchangeAddress)","sig_scheme":"bip322-simple-p2wpkh-v0","proof_b64":"\(Self.historicalExchangeProofB64)","status":"proof_pending","trading_enabled":false,"verified":false,"gate_status":"UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE","detail":"BIP-322 verified; gate closed"}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        let proofResp = try await client.submitProof(
            origin: origin,
            request: WalletLinkProofRequest(
                pairingId: "p1",
                requestId: "req_1",
                address: Self.historicalExchangeAddress,
                proofB64: Self.historicalExchangeProofB64
            ),
            deviceCredential: "cred_secret_123"
        )
        XCTAssertEqual(proofResp.status, .proofPending)
        XCTAssertFalse(proofResp.verified)
        XCTAssertFalse(proofResp.tradingEnabled)
        XCTAssertEqual(proofResp.gateStatus, "UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE")

        // 8. Revoke binds pairing_id & status == revoked (rejects wrong pairing_id) and sends protocol
        var capturedRevokeBody: [String: Any]?
        StubURLProtocol.handler = { req in
            if let stream = req.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var d = Data()
                var buf = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buf, maxLength: buf.count)
                    if n > 0 { d.append(buf, count: n) } else { break }
                }
                capturedRevokeBody = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
            }
            let payload = """
            {"protocol":"sentinel-wallet-link/v1","pairing_id":"p_wrong","status":"revoked","revoked_by":"wallet","preserved_historical_binding":null,"new_intents_blocked":true}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        do {
            _ = try await client.revokePairing(origin: origin, pairingId: "p1", reason: "user_revoke", deviceCredential: "cred_secret_123")
            XCTFail("Expected malformedSchema on revoke pairing_id mismatch")
        } catch let err as WalletLinkError {
            guard case .malformedSchema = err else { return XCTFail("Expected malformedSchema, got \(err)") }
        }
        XCTAssertEqual(capturedRevokeBody?["protocol"] as? String, "sentinel-wallet-link/v1")
        XCTAssertEqual(capturedRevokeBody?["pairing_id"] as? String, "p1")

        // 9. Legacy sig_scheme rejected fail-closed before network call
        do {
            _ = try await client.submitProof(
                origin: origin,
                request: WalletLinkProofRequest(
                    pairingId: "p1",
                    requestId: "req_1",
                    address: Self.historicalExchangeAddress,
                    sigScheme: "bip322-simple-p2wpkh",
                    proofB64: Self.historicalExchangeProofB64
                ),
                deviceCredential: "cred_secret_123"
            )
            XCTFail("Expected proofUnsupported")
        } catch let err as WalletLinkError {
            guard case .proofUnsupported = err else { return XCTFail("Expected proofUnsupported, got \(err)") }
        }

        // 10. Offline Exchange returns .networkUnavailable gracefully without crashing standalone wallet
        StubURLProtocol.handler = { _ in
            throw URLError(.cannotConnectToHost)
        }
        do {
            _ = try await client.pollStatus(origin: origin, pairingId: "p1", deviceCredential: "cred_secret_123")
            XCTFail("Expected networkUnavailable")
        } catch let err as WalletLinkError {
            guard case .networkUnavailable = err else { return XCTFail("Expected networkUnavailable, got \(err)") }
        }
    }

    func testExchangePublishedGoldenFixtureAndWireRequestSchemasConformance() throws {
        // 1. Exchange-published canonical golden fixture (evidence/int02r_wallet_link_v1_golden_fixture.json,
        //    SHA-256 770ddf4b3e3ec23b7ed1c33816f47779155c756d5d425c1fac8b09c13dde8689)
        let goldenChallengeJSON = "{\"account_ref\":\"acctref_0123456789abcdef01234567\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"4749eb8b297ca1304cf861dad2dad64389168e45a30af331f5be262fa27822b0\",\"expires_at_ms\":1765700300000,\"network\":\"regtest\",\"nonce\":\"00112233445566778899aabbccddeeff\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_000102030405060708090a0b0c0d0e0f\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_0102030405060708090a0b0c\",\"scope\":\"ownership_proof\",\"wallet_address\":\"bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw\"}"
        let parsed = try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(goldenChallengeJSON.utf8))
        let canonical = try WalletLinkCanonicalJSON.canonicalJSONString(for: parsed)
        XCTAssertEqual(canonical, goldenChallengeJSON)
        let domainMsg = try WalletLinkCanonicalJSON.domainSeparatedMessage(for: parsed)
        XCTAssertEqual(domainMsg, Self.historicalExchangeMessage)
        _ = try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64(Self.historicalExchangeProofB64)

        // 2. Verify start/status/revoke request JSON keys match Exchange #[serde(deny_unknown_fields)] structs exactly
        let startReq = WalletLinkStartRequest(chainInstanceId: Self.sampleCheckpointHash, walletAddress: Self.historicalExchangeAddress)
        let startDict = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(startReq)) as? [String: Any]
        XCTAssertEqual(Set(startDict.map { Array($0.keys) } ?? []), Set(["protocol", "chain_id", "network", "chain_instance_id", "wallet_address"]))
        XCTAssertNil(startDict?["address"])

        let statusReq = WalletLinkStatusRequest(pairingId: "pair_001")
        let statusDict = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(statusReq)) as? [String: Any]
        XCTAssertEqual(Set(statusDict.map { Array($0.keys) } ?? []), Set(["protocol", "pairing_id"]))

        let revokeReq = WalletLinkRevokeRequest(pairingId: "pair_001", reason: "operator_revoke")
        let revokeDict = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(revokeReq)) as? [String: Any]
        XCTAssertEqual(Set(revokeDict.map { Array($0.keys) } ?? []), Set(["protocol", "pairing_id", "reason"]))

        // 3. Legacy `state` field (instead of `status`) must NOT decode as WalletLinkStatusResponse
        let legacyStateJSON = """
        {"protocol":"sentinel-wallet-link/v1","pairing_id":"p1","state":"pending","trading_enabled":false,"proof_profile_ratified":false}
        """
        XCTAssertThrowsError(try JSONDecoder().decode(WalletLinkStatusResponse.self, from: Data(legacyStateJSON.utf8)))
    }

    func testLoopbackHTTPSExplicitTestCATrustAndStrictHostnameValidation() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("int02rw-tls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let caKeyPath = tmpDir.appendingPathComponent("ca.key").path
        let caCertPath = tmpDir.appendingPathComponent("ca.crt").path
        let srvKeyPath = tmpDir.appendingPathComponent("server.key").path
        let srvCsrPath = tmpDir.appendingPathComponent("server.csr").path
        let srvCertPath = tmpDir.appendingPathComponent("server.crt").path
        let extPath = tmpDir.appendingPathComponent("server.ext").path
        let port = Int.random(in: 29600...30500)

        try """
        basicConstraints=CA:FALSE
        keyUsage=digitalSignature,keyEncipherment
        extendedKeyUsage=serverAuth
        subjectAltName=IP:127.0.0.1
        """.write(toFile: extPath, atomically: true, encoding: .utf8)

        // Generate ephemeral Test Root CA + server leaf certificate with SAN IP:127.0.0.1 ONLY (no localhost SAN)
        let genScript = """
        set -euo pipefail
        /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$1" -out "$2" -days 1 -subj "/CN=Sentinel-Test-CA" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
        /usr/bin/openssl req -newkey rsa:2048 -nodes -keyout "$3" -out "$4" -subj "/CN=127.0.0.1"
        /usr/bin/openssl x509 -req -in "$4" -CA "$2" -CAkey "$1" -CAcreateserial -out "$5" -days 1 -extfile "$6"
        """
        let openssl = Process()
        openssl.executableURL = URL(fileURLWithPath: "/bin/bash")
        openssl.arguments = ["-c", genScript, "_", caKeyPath, caCertPath, srvKeyPath, srvCsrPath, srvCertPath, extPath]
        openssl.standardOutput = FileHandle.nullDevice
        openssl.standardError = FileHandle.nullDevice
        try openssl.run()
        openssl.waitUntilExit()
        guard openssl.terminationStatus == 0 else {
            throw XCTSkip("openssl unavailable or unsupported -addext on host")
        }

        // Launch minimal loopback HTTPS test server returning valid /api/v1/wallet-link/status JSON
        let serverScript = """
        import http.server, ssl, json, sys
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                length = int(self.headers.get('Content-Length', 0))
                _ = self.rfile.read(length)
                body = json.dumps({"protocol": "sentinel-wallet-link/v1", "pairing_id": "p_tls", "status": "pending", "trading_enabled": False, "proof_profile_ratified": False, "challenge": None, "signing_message": None}).encode()
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            def log_message(self, *args): pass
        srv = http.server.HTTPServer(('127.0.0.1', int(sys.argv[1])), Handler)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(certfile=sys.argv[2], keyfile=sys.argv[3])
        srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
        srv.serve_forever()
        """
        let srvProc = Process()
        srvProc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        srvProc.arguments = ["-c", serverScript, "\(port)", srvCertPath, srvKeyPath]
        srvProc.standardOutput = FileHandle.nullDevice
        srvProc.standardError = FileHandle.nullDevice
        try srvProc.run()
        defer {
            srvProc.terminate()
            srvProc.waitUntilExit()
        }
        try await Task.sleep(nanoseconds: 400_000_000)

        let pem = try String(contentsOfFile: caCertPath, encoding: .utf8)
        let anchors = try WalletLinkTLS.loadCertificates(fromPEM: pem)

        // 1. Trusted explicit test CA + matching IP SAN (127.0.0.1) SUCCEEDS over HTTPS
        let trustedClient = try WalletLinkClient(
            trustedOrigins: ["https://127.0.0.1:\(port)"],
            trustedAnchorCertificates: anchors,
            timeoutInterval: 5.0
        )
        let okStatus = try await trustedClient.pollStatus(
            origin: "https://127.0.0.1:\(port)",
            pairingId: "p_tls",
            deviceCredential: "cred_tls_123"
        )
        XCTAssertEqual(okStatus.status, .pending)

        // 2. Untrusted client (no test CA anchor) FAILS CLOSED (no TLS bypass)
        let untrustedClient = try WalletLinkClient(
            trustedOrigins: ["https://127.0.0.1:\(port)"],
            timeoutInterval: 5.0
        )
        do {
            _ = try await untrustedClient.pollStatus(
                origin: "https://127.0.0.1:\(port)",
                pairingId: "p_tls",
                deviceCredential: "cred_tls_123"
            )
            XCTFail("Expected untrusted self-signed cert to fail closed")
        } catch let err as WalletLinkError {
            guard case .networkUnavailable = err else { return XCTFail("Expected networkUnavailable TLS rejection, got \(err)") }
        }

        // 3. Hostname mismatch (localhost not in cert SAN IP:127.0.0.1) FAILS CLOSED even with trusted test CA
        let wrongHostClient = try WalletLinkClient(
            trustedOrigins: ["https://localhost:\(port)"],
            trustedAnchorCertificates: anchors,
            timeoutInterval: 5.0
        )
        do {
            _ = try await wrongHostClient.pollStatus(
                origin: "https://localhost:\(port)",
                pairingId: "p_tls",
                deviceCredential: "cred_tls_123"
            )
            XCTFail("Expected TLS hostname mismatch to fail closed")
        } catch let err as WalletLinkError {
            guard case .networkUnavailable = err else { return XCTFail("Expected networkUnavailable hostname mismatch, got \(err)") }
        }
    }
}
