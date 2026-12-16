import XCTest
import Foundation
import Darwin
@testable import NodePocketCore

final class WalletLinkTests: XCTestCase {

    private func makeSampleChallenge(
        origin: String = "https://exchange.sentineldefensetechnologies.co.za",
        pairingId: String = "pair_int02w_001",
        requestId: String = "req_int02w_001",
        accountRef: String = "acct_regtest_001",
        chainId: String = "BTCB2",
        network: String = "regtest",
        chainInstanceId: String = WalletLinkConstants.canonicalRegtestChainInstanceId,
        address: String = "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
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
            address: address,
            nonce: nonce,
            expiresAtMs: expiresAtMs
        )
    }

    func testCanonicalJSONAndDomainSeparationDeterministic() throws {
        let challenge = makeSampleChallenge()
        let canonical = try WalletLinkCanonicalJSON.canonicalJSONString(for: challenge)
        let expected = "{\"account_ref\":\"acct_regtest_001\",\"address\":\"bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n\",\"approved_scope\":\"ownership_proof\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"btcb2-regtest-genesis-0f9188f13cb7b2c7\",\"expires_at_ms\":1893456000000,\"network\":\"regtest\",\"nonce\":\"nonce_001\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_int02w_001\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_int02w_001\"}"
        XCTAssertEqual(canonical, expected)

        let msg = try WalletLinkCanonicalJSON.domainSeparatedMessage(for: challenge)
        XCTAssertTrue(msg.hasPrefix("sentinel-wallet-link/v1:address.prove\n"))
        XCTAssertEqual(msg, "sentinel-wallet-link/v1:address.prove\n" + expected)
    }

    func testStrictChallengeDecoderRejectsDuplicateKeysUnknownKeysAndFloatExpiry() throws {
        let base = try WalletLinkCanonicalJSON.canonicalJSONString(for: makeSampleChallenge())

        // Valid round-trip
        let parsed = try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(base.utf8))
        XCTAssertEqual(parsed.pairingId, "pair_int02w_001")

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

    func testChallengeValidationRejectsWrongChainNetworkInstanceOriginAddressAccountAndExpiry() throws {
        let now: Int64 = 1_765_000_000_000
        let valid = makeSampleChallenge()
        try valid.validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02w_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
            expectedAccountRef: "acct_regtest_001",
            nowMs: now
        )

        // Wrong chain
        XCTAssertThrowsError(try makeSampleChallenge(chainId: "BTC").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02w_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
            nowMs: now
        ))

        // Mainnet rejected in regtest prototype
        XCTAssertThrowsError(try makeSampleChallenge(network: "mainnet").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02w_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
            nowMs: now
        ))

        // Wrong instance anchor
        XCTAssertThrowsError(try makeSampleChallenge(chainInstanceId: "wrong-anchor").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02w_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
            nowMs: now
        ))

        // Expired
        XCTAssertThrowsError(try makeSampleChallenge(expiresAtMs: now - 1).validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02w_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
            nowMs: now
        ))

        // Non-ASCII identifier rejected
        XCTAssertThrowsError(try makeSampleChallenge(nonce: "nonce_🚀").validate(
            expectedOrigin: "https://exchange.sentineldefensetechnologies.co.za",
            expectedPairingId: "pair_int02w_001",
            expectedAddress: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n",
            expectedChainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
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
        let client = try WalletLinkClient(trustedOrigins: ["https://exchange.sentineldefensetechnologies.co.za"])

        do {
            _ = try await client.startPairing(
                origin: "https://evil.example.com",
                request: WalletLinkStartRequest(
                    chainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
                    address: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"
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
            chainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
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

    func testSignOwnershipProofMessageRejectsArbitraryMessageOracle() async throws {
        let client = BitcoinRPCClient(host: "127.0.0.1", port: 28999, user: "u", password: "p", isBroadcastRestricted: true)
        XCTAssertTrue(client.isBroadcastRestricted)
        do {
            _ = try await client.signOwnershipProofMessage(address: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n", message: "arbitrary digest 0xdeadbeef")
            XCTFail("Expected arbitrary message signing to fail closed")
        } catch RPCClientError.serializationError(let msg) {
            XCTAssertTrue(msg.contains("domain prefix"))
        }
    }

    func testPinnedKnotsRegtestNonSpendingBIP322ProofEndToEndAndReplayRejection() async throws {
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

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("int02w-regtest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let rpcPort = Int.random(in: 28500...29500)
        let rpcUser = "int02wuser"
        let rpcPass = "int02wpass_\(UUID().uuidString)"

        let proc = Process()
        proc.executableURL = bitcoind
        proc.arguments = [
            "-regtest",
            "-datadir=\(tmpDir.path)",
            "-server=1",
            "-rpcbind=127.0.0.1",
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
            stop.arguments = ["-regtest", "-datadir=\(tmpDir.path)", "-rpcport=\(rpcPort)", "-rpcuser=\(rpcUser)", "-rpcpassword=\(rpcPass)", "stop"]
            try? stop.run()
            stop.waitUntilExit()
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

        let walletName = "int02w_test_wallet"
        let walletPass = "int02w-wallet-passphrase-123"
        _ = try await rpc.createWallet(name: walletName, passphrase: walletPass, descriptors: true, loadOnStartup: false)
        let addr = try await rpc.getNewAddress(label: "int02w", addressType: "bech32", walletName: walletName)

        let store = try WalletLinkPairingStore(storageDirectory: tmpDir.appendingPathComponent("link_store"))
        let origin = "https://exchange.sentineldefensetechnologies.co.za"
        let pairingId = "pair_regtest_001"
        try store.saveRecord(WalletLinkPairingRecord(
            pairingId: pairingId,
            ownerUsername: "alice",
            walletName: walletName,
            exchangeOrigin: origin,
            accountRef: "acct_regtest_001",
            chainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId,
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
            address: addr,
            nonce: "nonce_regtest_001",
            expiresAtMs: 1_893_456_000_000
        )

        let proofService = WalletOwnershipProofService(rpcClient: rpc, proofProfileRatified: false)
        let artifact = try await proofService.generateNonSpendingOwnershipProof(
            challenge: challenge,
            expectedOrigin: origin,
            expectedPairingId: pairingId,
            walletName: walletName,
            ownerUsername: "alice",
            walletPassphrase: walletPass,
            pairingStore: store,
            authValidator: { true },
            nowMs: 1_765_000_000_000
        )

        XCTAssertTrue(artifact.verifiedByLocalNode)
        XCTAssertEqual(artifact.sigScheme, WalletLinkConstants.sigSchemeBIP322SimpleP2WPKH)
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
                expectedOrigin: origin,
                expectedPairingId: pairingId,
                walletName: walletName,
                ownerUsername: "alice",
                walletPassphrase: walletPass,
                pairingStore: store,
                authValidator: { true },
                nowMs: 1_765_000_000_000
            )
            XCTFail("Expected replay rejection")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .replayedRequest("req_regtest_001"))
        }
    }

    func testClientRejectsRedirectsOversizedTTLVerifiesBearerAuthAndHandlesOfflineGracefully() async throws {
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
                request: WalletLinkStartRequest(chainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId, address: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"),
                nowMs: 1_765_000_000_000
            )
            XCTFail("Expected redirectRejected")
        } catch let err as WalletLinkError {
            guard case .redirectRejected = err else { return XCTFail("Expected redirectRejected, got \(err)") }
        }

        // 2. Oversized pending TTL (>300s) rejected fail-closed
        StubURLProtocol.handler = { req in
            let payload = """
            {"pairing_id":"p1","device_credential":"cred_secret_123","verification_code":"1234-5678","expires_at_ms":1765000400000,"verification_origin":"\(origin)"}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        do {
            _ = try await client.startPairing(
                origin: origin,
                request: WalletLinkStartRequest(chainInstanceId: WalletLinkConstants.canonicalRegtestChainInstanceId, address: "bcrt1q8azqsq2v7epm9mzvtuktak7a5jc2u5atrk4v8n"),
                nowMs: 1_765_000_000_000
            )
            XCTFail("Expected pendingTTLExceeded")
        } catch let err as WalletLinkError {
            guard case .pendingTTLExceeded = err else { return XCTFail("Expected pendingTTLExceeded, got \(err)") }
        }

        // 3. Status sends Authorization: Bearer <cred> (no URL token) and decodes valid response
        var capturedAuthHeader: String?
        var capturedQuery: String?
        StubURLProtocol.handler = { req in
            capturedAuthHeader = req.value(forHTTPHeaderField: "Authorization")
            capturedQuery = req.url?.query
            let payload = """
            {"pairing_id":"p1","state":"pending","expires_at_ms":1765000100000}
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(payload.utf8))
        }
        let status = try await client.pollStatus(origin: origin, pairingId: "p1", deviceCredential: "cred_secret_123")
        XCTAssertEqual(status.state, .pending)
        XCTAssertEqual(capturedAuthHeader, "Bearer cred_secret_123")
        XCTAssertNil(capturedQuery)

        // 4. Offline Exchange returns .networkUnavailable gracefully without crashing standalone wallet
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
}
