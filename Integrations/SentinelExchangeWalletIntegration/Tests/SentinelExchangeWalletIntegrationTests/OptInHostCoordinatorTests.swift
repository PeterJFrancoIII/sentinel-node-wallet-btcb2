import XCTest
import Foundation
import NodePocketCore
@testable import SentinelExchangeWalletIntegration

final class OptInHostCoordinatorTests: XCTestCase {
    private struct MockSessionProvider: LocalOperatorSessionProvider {
        let provider: @Sendable () -> WalletAuthCapability?
        func currentActiveSession() async -> WalletAuthCapability? { provider() }
    }

    private struct MockAuthorizer: WalletOwnershipProofAuthorizer {
        let handler: @Sendable (OwnershipProofConsent) async throws -> Bool
        func authorizeOwnershipProof(consent: OwnershipProofConsent) async throws -> Bool {
            try await handler(consent)
        }
    }

    private func pinnedINT03FixtureURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("integration/fixtures/int03_trade_preview_v1_golden_fixture.json")
    }

    // MARK: - W1: Actual Host Pinned INT-03 Golden Fixture Loader (SHA256 a60dae0b...)

    func testActualHostPinnedINT03GoldenFixtureValidatesWithFixtureClockRejectsRealClockAndTamper() throws {
        let fixtureURL = pinnedINT03FixtureURL()

        // 1. Exact pinned fixture validates cleanly with explicit fixed fixture clock
        let validated = try SentinelExchangeOptInHostCoordinator.loadPinnedINT03GoldenFixturePreview(
            fixtureURL: fixtureURL,
            overrideNowMs: 1_765_700_000_000
        )
        XCTAssertEqual(validated.displayModel.requestId, "req_int03_preview_0001")
        XCTAssertEqual(validated.displayModel.pairingId, "pair_int03_synth_0001")
        XCTAssertEqual(validated.displayModel.accountRef, "acctref_maker_synth_0001")
        XCTAssertEqual(validated.displayModel.origin, "https://localhost:18443")
        XCTAssertEqual(validated.displayModel.participantRole, .maker)
        XCTAssertEqual(validated.displayModel.intentSHA256, "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652")
        XCTAssertFalse(validated.displayModel.canSignOrBroadcast)

        // 2. Real wall clock rejects the historical 2025 fixture fail-closed as expired
        XCTAssertThrowsError(try SentinelExchangeOptInHostCoordinator.loadPinnedINT03GoldenFixturePreview(
            fixtureURL: fixtureURL,
            overrideNowMs: nil
        )) { err in
            guard case .expired = err as? TradePreviewError else {
                return XCTFail("Expected TradePreviewError.expired, got \(err)")
            }
        }

        // 3. Tampered fixture copy fails SHA-256 verification before decoding (never displayed)
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("tampered-int03-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }
        var tampered = try Data(contentsOf: fixtureURL)
        tampered.append(0x20)
        try tampered.write(to: tmpFile)
        XCTAssertThrowsError(try SentinelExchangeOptInHostCoordinator.loadPinnedINT03GoldenFixturePreview(
            fixtureURL: tmpFile,
            overrideNowMs: 1_765_700_000_000
        ))
    }

    // MARK: - W2: Full Real Coordinator Lifecycle via Mock Exchange Transport + Spy RPC

    func testOptInHostCoordinatorFullLifecycleDelayedResurrectionAndRelockOnUncertainUnlockError() async throws {
        final class MockExchangeProtocol: URLProtocol {
            nonisolated(unsafe) static var pathsCalled: [String] = []
            nonisolated(unsafe) static var lastAuthHeader: String?
            nonisolated(unsafe) static var challengeJSON: [String: Any] = [:]
            nonisolated(unsafe) static var signingMessage: String = ""
            nonisolated(unsafe) static var previewEnvelopeData: Data = Data()
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let path = request.url?.path ?? ""
                Self.pathsCalled.append(path)
                Self.lastAuthHeader = request.value(forHTTPHeaderField: "Authorization")

                let payload: Data
                switch path {
                case "/api/v1/wallet-link/start":
                    payload = try! JSONSerialization.data(withJSONObject: [
                        "protocol": "sentinel-wallet-link/v1",
                        "pairing_id": "pair_int03_synth_0001",
                        "device_credential": "devcred_secret_mock_001",
                        "verification_code": "K9M2-P4Q7",
                        "expires_at_ms": 1_765_700_300_000,
                        "verification_origin": "https://localhost:18443",
                        "chain_id": "BTCB2",
                        "network": "regtest",
                        "chain_instance_id": "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b",
                        "status": "pending"
                    ])
                case "/api/v1/wallet-link/status":
                    payload = try! JSONSerialization.data(withJSONObject: [
                        "protocol": "sentinel-wallet-link/v1",
                        "pairing_id": "pair_int03_synth_0001",
                        "status": "browser_approved",
                        "trading_enabled": false,
                        "proof_profile_ratified": false,
                        "expires_at_ms": 1_765_700_300_000,
                        "account_ref": "acctref_maker_synth_0001",
                        "challenge": Self.challengeJSON,
                        "signing_message": Self.signingMessage
                    ])
                case "/api/v1/wallet-link/proof":
                    payload = try! JSONSerialization.data(withJSONObject: [
                        "pairing_id": "pair_int03_synth_0001",
                        "request_id": "req_int04vw_001",
                        "address": "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
                        "sig_scheme": "bip322-simple-p2wpkh-v0",
                        "proof_b64": "AkgwRQIhANbU3VEfXHAakSYhdOsyl7l7Zwdc+Dsvzp206e6iIQ4yAiBwCHrqTOMH6Ht16uyZ4gMeUzQjIUf0SLPoa/okjX6pJQEhA081W9y3zAr3KO88zrlhXZBoS7Wyyl+FmrDwtwQHWHGq",
                        "status": "proof_pending",
                        "trading_enabled": false,
                        "verified": false,
                        "gate_status": "UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE"
                    ])
                case "/api/v1/wallet-link/trade-preview":
                    payload = Self.previewEnvelopeData
                case "/api/v1/wallet-link/revoke":
                    payload = try! JSONSerialization.data(withJSONObject: [
                        "protocol": "sentinel-wallet-link/v1",
                        "pairing_id": "pair_int03_synth_0001",
                        "status": "revoked"
                    ])
                default:
                    payload = Data("{}".utf8)
                }
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: payload)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        final class MockRPCProtocol: URLProtocol {
            nonisolated(unsafe) static var methods: [String] = []
            nonisolated(unsafe) static var checkpointHash: String = ""
            nonisolated(unsafe) static var cannedProof: String = ""
            nonisolated(unsafe) static var failUnlockWithUncertainError: Bool = false
            nonisolated(unsafe) static var onAfterUnlock: (@Sendable () -> Void)?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let bodyData: Data
                if let b = request.httpBody {
                    bodyData = b
                } else if let stream = request.httpBodyStream {
                    stream.open(); defer { stream.close() }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    var acc = Data()
                    while stream.hasBytesAvailable {
                        let n = stream.read(&buf, maxLength: buf.count)
                        if n <= 0 { break }
                        acc.append(buf, count: n)
                    }
                    bodyData = acc
                } else { bodyData = Data() }
                let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                let method = json["method"] as? String ?? "unknown"
                let params = json["params"] as? [Any] ?? []
                Self.methods.append(method)

                if method == "walletpassphrase" && Self.failUnlockWithUncertainError {
                    client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                    return
                }
                if method == "walletpassphrase" {
                    Self.onAfterUnlock?()
                }

                let res: Any
                switch method {
                case "getblockchaininfo":
                    res = ["chain": "regtest", "blocks": 105, "headers": 105, "bestblockhash": Self.checkpointHash, "verificationprogress": 1.0, "initialblockdownload": false, "pruned": false]
                case "getblockhash":
                    res = ((params.first as? Int ?? 0) == 0) ? WalletLinkConstants.canonicalRegtestGenesisHash : Self.checkpointHash
                case "getaddressinfo":
                    res = ["address": params.first as? String ?? "", "ismine": true, "iswitness": true, "witness_version": 0]
                case "walletpassphrase", "walletlock":
                    res = NSNull()
                case "signmessage":
                    res = Self.cannedProof
                case "verifymessage":
                    res = true
                default:
                    res = NSNull()
                }
                let payload = try! JSONSerialization.data(withJSONObject: ["result": res, "error": NSNull(), "id": json["id"] ?? 1])
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: payload)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        let origin = "https://localhost:18443"
        let btcb2Hash = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
        let btcHash = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
        let addr = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"
        let nowMs: Int64 = 1_765_700_000_000
        let expiresAtMs: Int64 = 1_765_700_300_000
        let activeSession = WalletAuthCapability(id: UUID(), username: "alice", expiresAt: Date(timeIntervalSince1970: Double(expiresAtMs + 60_000) / 1000.0))

        // Extract exact 16-key envelope from pinned INT-03 golden fixture for mock trade-preview response
        let rawFixture = try Data(contentsOf: pinnedINT03FixtureURL())
        let rootAST = try TradePreviewCanonicalJSON.parseStrict(from: rawFixture)
        guard case .object(let members) = rootAST,
              let envVal = members.first(where: { $0.key == "envelope" })?.value else {
            return XCTFail("Missing envelope in INT-03 fixture")
        }
        MockExchangeProtocol.previewEnvelopeData = Data(TradePreviewCanonicalJSON.canonicalJSONString(for: envVal).utf8)

        let challenge = WalletLinkChallenge(
            protocolId: WalletLinkConstants.protocolId,
            operation: WalletLinkConstants.operationAddressProve,
            pairingId: "pair_int03_synth_0001",
            requestId: "req_int04vw_001",
            origin: origin,
            accountRef: "acctref_maker_synth_0001",
            chainId: WalletLinkConstants.supportedChainId,
            network: WalletLinkConstants.supportedNetwork,
            chainInstanceId: btcb2Hash,
            walletAddress: addr,
            nonce: "nonce_int04vw_001",
            expiresAtMs: expiresAtMs
        )
        let challengeData = try JSONEncoder().encode(challenge)
        MockExchangeProtocol.challengeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: challengeData) as? [String: Any])
        MockExchangeProtocol.signingMessage = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: challenge)
        MockExchangeProtocol.pathsCalled = []

        MockRPCProtocol.checkpointHash = btcb2Hash
        // Valid 2-item BIP-322 P2WPKH witness base64 (exact synthetic witness from WalletLinkTests)
        MockRPCProtocol.cannedProof = "AkgwRQIhANbU3VEfXHAakSYhdOsyl7l7Zwdc+Dsvzp206e6iIQ4yAiBwCHrqTOMH6Ht16uyZ4gMeUzQjIUf0SLPoa/okjX6pJQEhA081W9y3zAr3KO88zrlhXZBoS7Wyyl+FmrDwtwQHWHGq"
        MockRPCProtocol.methods = []
        MockRPCProtocol.failUnlockWithUncertainError = false
        MockRPCProtocol.onAfterUnlock = nil

        let exchCfg = URLSessionConfiguration.ephemeral
        exchCfg.protocolClasses = [MockExchangeProtocol.self]
        let rpcCfg = URLSessionConfiguration.ephemeral
        rpcCfg.protocolClasses = [MockRPCProtocol.self]

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("int04vw-host-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = try WalletLinkPairingStore(storageDirectory: tmpDir)
        let client = try WalletLinkClient(trustedOrigins: [origin], urlSession: URLSession(configuration: exchCfg))
        let rpc = BitcoinRPCClient(host: "127.0.0.1", port: 28999, user: "u", password: "p", urlSession: URLSession(configuration: rpcCfg), isBroadcastRestricted: true)
        let cp = try WalletLinkChainCheckpoint(checkpointHeight: 101, chainInstanceId: btcb2Hash)
        let sessionProvider = MockSessionProvider { activeSession }
        let proofService = WalletOwnershipProofService(
            rpcClient: rpc,
            checkpoint: cp,
            authorizer: MockAuthorizer { _ in true },
            sessionProvider: sessionProvider,
            clock: { nowMs }
        )
        let coordinator = SentinelExchangeOptInHostCoordinator(
            trustedOrigin: origin,
            ownerUsername: "alice",
            walletName: "regtest_wallet",
            selectedAddress: addr,
            checkpointHeight: 101,
            btcb2ChainInstanceId: btcb2Hash,
            client: client,
            pairingStore: store,
            proofService: proofService,
            sessionProvider: sessionProvider,
            clock: { nowMs }
        )

        // 1. startPairing persists record + protected credential
        let started = try await coordinator.startPairing()
        XCTAssertEqual(started.pairingId, "pair_int03_synth_0001")
        XCTAssertEqual(started.state, .pending)
        XCTAssertEqual(try store.deviceCredential(forPairingId: started.pairingId, ownerUsername: "alice", walletName: "regtest_wallet"), "devcred_secret_mock_001")

        // 2. refreshStatus uses stored credential and updates state to .browserApproved + accountRef
        let refreshed = try await coordinator.refreshStatus(for: started)
        XCTAssertEqual(refreshed.state, .browserApproved)
        XCTAssertEqual(refreshed.accountRef, "acctref_maker_synth_0001")
        XCTAssertEqual(MockExchangeProtocol.lastAuthHeader, "Bearer devcred_secret_mock_001")

        // 3. Displayed challenge changed between UI review and proof execution -> rejected fail-closed with ZERO RPC calls!
        let mismatchedDisplayed = try DisplayedChallengeConsentSnapshot.fromDisplayedChallenge(
            WalletLinkChallenge(
                protocolId: WalletLinkConstants.protocolId, operation: WalletLinkConstants.operationAddressProve,
                pairingId: "pair_int03_synth_0001", requestId: "req_different_displayed", origin: origin,
                accountRef: "acctref_maker_synth_0001", chainId: WalletLinkConstants.supportedChainId,
                network: WalletLinkConstants.supportedNetwork, chainInstanceId: btcb2Hash,
                walletAddress: addr, nonce: "nonce_different", expiresAtMs: expiresAtMs
            ),
            displayedAtMs: nowMs
        )
        MockRPCProtocol.methods = []
        do {
            _ = try await coordinator.approveAndProve(for: refreshed, displayedChallenge: mismatchedDisplayed, walletPassphrase: "pass")
            XCTFail("Expected displayed-challenge mismatch to fail closed")
        } catch let err as WalletLinkError {
            guard case .staleAuthorityRejected = err else { return XCTFail("Expected staleAuthorityRejected, got \(err)") }
        }
        XCTAssertTrue(MockRPCProtocol.methods.isEmpty, "Displayed challenge mismatch must produce ZERO RPC/unlock/sign calls")

        // 4. Exact displayed challenge snapshot -> generates proof, submits to /proof, updates record to .proofPending (UNVERIFIED_NO_TRADING)
        let exactDisplayed = try DisplayedChallengeConsentSnapshot.fromDisplayedChallenge(
            challenge,
            serverSigningMessage: MockExchangeProtocol.signingMessage,
            displayedAtMs: nowMs
        )
        let (provedRec, artifact) = try await coordinator.approveAndProve(for: refreshed, displayedChallenge: exactDisplayed, walletPassphrase: "pass")
        XCTAssertEqual(provedRec.state, .proofPending)
        XCTAssertEqual(provedRec.verificationStatus, .unverifiedNoTrading)
        XCTAssertEqual(artifact.verificationStatus, .unverifiedNoTrading)
        XCTAssertTrue(MockExchangeProtocol.pathsCalled.contains("/api/v1/wallet-link/proof"))

        // 5. fetchValidatedPreview -> validates exact pinned INT-03 golden envelope via mock transport
        let preview = try await coordinator.fetchValidatedPreview(
            for: provedRec,
            requestId: "req_int03_preview_0001",
            participantRole: .maker,
            expectedBTCChainInstanceId: btcHash
        )
        XCTAssertEqual(preview.displayModel.intentSHA256, "1f24eefb1efc83d4693b0a192b1b1efbda09db22bedb12be1964ee3a2d613652")

        // 6. revokePairing -> revokes BOTH locally (credential deleted) AND remotely (/revoke)
        let (revokedRec, remoteOK) = try await coordinator.revokePairing(for: provedRec)
        XCTAssertEqual(revokedRec.state, .revoked)
        XCTAssertTrue(remoteOK)
        XCTAssertNil(try store.deviceCredential(forPairingId: started.pairingId, ownerUsername: "alice", walletName: "regtest_wallet"))

        // 7. Delayed status resurrection rejected fail-closed once locally .revoked
        XCTAssertThrowsError(try store.applyAuthenticatedStatusUpdate(
            pairingId: started.pairingId,
            ownerUsername: "alice",
            walletName: "regtest_wallet",
            newState: .browserApproved,
            verificationStatus: .unverifiedNoTrading,
            accountRef: "acctref_maker_synth_0001",
            nowMs: nowMs
        )) { err in
            guard case .staleAuthorityRejected = err as? WalletLinkError else {
                return XCTFail("Expected staleAuthorityRejected on delayed resurrection, got \(err)")
            }
        }

        // 8. Uncertain unlock error STILL executes walletLock unconditionally!
        let rec2 = WalletLinkPairingRecord(
            pairingId: "pair_unlock_err", ownerUsername: "alice", walletName: "regtest_wallet",
            exchangeOrigin: origin, accountRef: "acctref_maker_synth_0001", chainInstanceId: btcb2Hash,
            address: addr, verificationCode: "ZZ11-YY22", state: .browserApproved,
            expiresAtMs: expiresAtMs, createdAtMs: nowMs
        )
        try store.saveRecord(rec2)
        let ch2 = WalletLinkChallenge(
            protocolId: WalletLinkConstants.protocolId, operation: WalletLinkConstants.operationAddressProve,
            pairingId: "pair_unlock_err", requestId: "req_unlock_err", origin: origin,
            accountRef: "acctref_maker_synth_0001", chainId: WalletLinkConstants.supportedChainId,
            network: WalletLinkConstants.supportedNetwork, chainInstanceId: btcb2Hash,
            walletAddress: addr, nonce: "nonce_unlock_err", expiresAtMs: expiresAtMs
        )
        let msg2 = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: ch2)
        let consent2 = OwnershipProofConsent(
            sessionId: activeSession.id, pairingId: "pair_unlock_err", requestId: ch2.requestId,
            nonce: ch2.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice",
            walletName: "regtest_wallet", canonicalSigningMessage: msg2, approvedAtMs: nowMs,
            expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true
        )
        MockRPCProtocol.methods = []
        MockRPCProtocol.failUnlockWithUncertainError = true
        do {
            _ = try await proofService.generateNonSpendingOwnershipProof(
                challenge: ch2, consent: consent2, expectedOrigin: origin, expectedPairingId: "pair_unlock_err",
                walletName: "regtest_wallet", ownerUsername: "alice", walletPassphrase: "pass", pairingStore: store
            )
            XCTFail("Expected uncertain unlock error")
        } catch {
            // walletLock MUST have run even when walletPassphrase failed!
            XCTAssertTrue(MockRPCProtocol.methods.contains("walletpassphrase"))
            XCTAssertTrue(MockRPCProtocol.methods.contains("walletlock"))
            XCTAssertFalse(MockRPCProtocol.methods.contains("signmessage"))
        }

        // 9. Concurrent revocation AFTER walletPassphrase unlock and BEFORE signmessage -> skips signmessage & still relocks!
        MockRPCProtocol.failUnlockWithUncertainError = false
        let rec3 = WalletLinkPairingRecord(
            pairingId: "pair_post_unlock_revoke", ownerUsername: "alice", walletName: "regtest_wallet",
            exchangeOrigin: origin, accountRef: "acctref_maker_synth_0001", chainInstanceId: btcb2Hash,
            address: addr, verificationCode: "AA11-BB22", state: .browserApproved,
            expiresAtMs: expiresAtMs, createdAtMs: nowMs
        )
        try store.saveRecord(rec3)
        let ch3 = WalletLinkChallenge(
            protocolId: WalletLinkConstants.protocolId, operation: WalletLinkConstants.operationAddressProve,
            pairingId: "pair_post_unlock_revoke", requestId: "req_post_unlock_revoke", origin: origin,
            accountRef: "acctref_maker_synth_0001", chainId: WalletLinkConstants.supportedChainId,
            network: WalletLinkConstants.supportedNetwork, chainInstanceId: btcb2Hash,
            walletAddress: addr, nonce: "nonce_post_unlock_revoke", expiresAtMs: expiresAtMs
        )
        let msg3 = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: ch3)
        let consent3 = OwnershipProofConsent(
            sessionId: activeSession.id, pairingId: "pair_post_unlock_revoke", requestId: ch3.requestId,
            nonce: ch3.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice",
            walletName: "regtest_wallet", canonicalSigningMessage: msg3, approvedAtMs: nowMs,
            expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true
        )
        MockRPCProtocol.methods = []
        MockRPCProtocol.onAfterUnlock = {
            _ = try? store.revokeLocally(pairingId: "pair_post_unlock_revoke", ownerUsername: "alice", walletName: "regtest_wallet", nowMs: nowMs)
        }
        do {
            _ = try await proofService.generateNonSpendingOwnershipProof(
                challenge: ch3, consent: consent3, expectedOrigin: origin, expectedPairingId: "pair_post_unlock_revoke",
                walletName: "regtest_wallet", ownerUsername: "alice", walletPassphrase: "pass", pairingStore: store
            )
            XCTFail("Expected post-unlock revocation to prevent signmessage")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .pairingRevoked("pair_post_unlock_revoke"))
            XCTAssertTrue(MockRPCProtocol.methods.contains("walletpassphrase"))
            XCTAssertTrue(MockRPCProtocol.methods.contains("walletlock"))
            XCTAssertFalse(MockRPCProtocol.methods.contains("signmessage"))
        }

        // 10. INT-04XW W2: saveRecord refuses overwriting terminal .revoked record (idempotent duplicate still accepted)
        XCTAssertNoThrow(try store.saveRecord(revokedRec)) // exact idempotent duplicate ok
        var resurrectedAttempt = revokedRec
        resurrectedAttempt.state = .browserApproved
        XCTAssertThrowsError(try store.saveRecord(resurrectedAttempt, deviceCredential: "injected_cred")) { err in
            guard case .staleAuthorityRejected = err as? WalletLinkError else {
                return XCTFail("Expected staleAuthorityRejected on saveRecord overwrite of revoked record, got \(err)")
            }
        }
        XCTAssertEqual(try store.record(pairingId: revokedRec.pairingId, ownerUsername: "alice", walletName: "regtest_wallet").state, .revoked)

        // 11. INT-04XW W2: Revocation during pre-unlock node/ownership RPC (getaddressinfo) -> fails BEFORE walletPassphrase!
        MockRPCProtocol.onAfterUnlock = nil
        let rec4 = WalletLinkPairingRecord(
            pairingId: "pair_pre_unlock_rpc_revoke", ownerUsername: "alice", walletName: "regtest_wallet",
            exchangeOrigin: origin, accountRef: "acctref_maker_synth_0001", chainInstanceId: btcb2Hash,
            address: addr, verificationCode: "CC11-DD22", state: .browserApproved,
            expiresAtMs: expiresAtMs, createdAtMs: nowMs
        )
        try store.saveRecord(rec4)
        let ch4 = WalletLinkChallenge(
            protocolId: WalletLinkConstants.protocolId, operation: WalletLinkConstants.operationAddressProve,
            pairingId: "pair_pre_unlock_rpc_revoke", requestId: "req_pre_unlock_rpc_revoke", origin: origin,
            accountRef: "acctref_maker_synth_0001", chainId: WalletLinkConstants.supportedChainId,
            network: WalletLinkConstants.supportedNetwork, chainInstanceId: btcb2Hash,
            walletAddress: addr, nonce: "nonce_pre_unlock_rpc_revoke", expiresAtMs: expiresAtMs
        )
        let msg4 = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: ch4)
        let consent4 = OwnershipProofConsent(
            sessionId: activeSession.id, pairingId: "pair_pre_unlock_rpc_revoke", requestId: ch4.requestId,
            nonce: ch4.nonce, address: addr, expectedOrigin: origin, ownerUsername: "alice",
            walletName: "regtest_wallet", canonicalSigningMessage: msg4, approvedAtMs: nowMs,
            expiresAtMs: expiresAtMs, operatorConfirmedNonSpending: true
        )
        // Use a dedicated spy that revokes during getaddressinfo
        final class PreUnlockRevokeRPCProtocol: URLProtocol {
            nonisolated(unsafe) static var methods: [String] = []
            nonisolated(unsafe) static var checkpointHash: String = ""
            nonisolated(unsafe) static var onGetAddressInfo: (@Sendable () -> Void)?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let bodyData: Data
                if let b = request.httpBody { bodyData = b }
                else if let stream = request.httpBodyStream {
                    stream.open(); defer { stream.close() }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    var acc = Data()
                    while stream.hasBytesAvailable {
                        let n = stream.read(&buf, maxLength: buf.count)
                        if n <= 0 { break }
                        acc.append(buf, count: n)
                    }
                    bodyData = acc
                } else { bodyData = Data() }
                let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                let method = json["method"] as? String ?? "unknown"
                let params = json["params"] as? [Any] ?? []
                Self.methods.append(method)
                if method == "getaddressinfo" { Self.onGetAddressInfo?() }
                let res: Any
                switch method {
                case "getblockchaininfo":
                    res = ["chain": "regtest", "blocks": 105, "headers": 105, "bestblockhash": Self.checkpointHash, "verificationprogress": 1.0, "initialblockdownload": false, "pruned": false]
                case "getblockhash":
                    res = ((params.first as? Int ?? 0) == 0) ? WalletLinkConstants.canonicalRegtestGenesisHash : Self.checkpointHash
                case "getaddressinfo":
                    res = ["address": params.first as? String ?? "", "ismine": true, "iswitness": true, "witness_version": 0]
                default:
                    res = NSNull()
                }
                let payload = try! JSONSerialization.data(withJSONObject: ["result": res, "error": NSNull(), "id": json["id"] ?? 1])
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: payload)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        PreUnlockRevokeRPCProtocol.checkpointHash = btcb2Hash
        PreUnlockRevokeRPCProtocol.methods = []
        PreUnlockRevokeRPCProtocol.onGetAddressInfo = {
            _ = try? store.revokeLocally(pairingId: "pair_pre_unlock_rpc_revoke", ownerUsername: "alice", walletName: "regtest_wallet", nowMs: nowMs)
        }
        let preUnlockCfg = URLSessionConfiguration.ephemeral
        preUnlockCfg.protocolClasses = [PreUnlockRevokeRPCProtocol.self]
        let preUnlockRPC = BitcoinRPCClient(host: "127.0.0.1", port: 28999, user: "u", password: "p", urlSession: URLSession(configuration: preUnlockCfg), isBroadcastRestricted: true)
        let preUnlockService = WalletOwnershipProofService(
            rpcClient: preUnlockRPC, checkpoint: cp,
            authorizer: MockAuthorizer { _ in true },
            sessionProvider: sessionProvider,
            clock: { nowMs }
        )
        do {
            _ = try await preUnlockService.generateNonSpendingOwnershipProof(
                challenge: ch4, consent: consent4, expectedOrigin: origin, expectedPairingId: "pair_pre_unlock_rpc_revoke",
                walletName: "regtest_wallet", ownerUsername: "alice", walletPassphrase: "pass", pairingStore: store
            )
            XCTFail("Expected revocation during pre-unlock RPC to block walletPassphrase")
        } catch let err as WalletLinkError {
            XCTAssertEqual(err, .pairingRevoked("pair_pre_unlock_rpc_revoke"))
            XCTAssertFalse(PreUnlockRevokeRPCProtocol.methods.contains("walletpassphrase"), "Must NOT call walletPassphrase if revoked during pre-unlock RPC")
            XCTAssertFalse(PreUnlockRevokeRPCProtocol.methods.contains("signmessage"))
        }
    }

    // MARK: - W1: Disposable H5 Native Test Host Composition Build & Fail-Closed Context Check

    func testH5DisposableNativeTestHostCompositionFailsClosedOnMissingAuthoritativeContextAndPreservesGuards() async throws {
        let btcb2Hash = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
        let btcHash = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
        let origin = "https://localhost:18443"
        let addr = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"

        // 1. Missing pinned test CA DER rejected fail-closed
        XCTAssertThrowsError(try H5SanitizedManifestContext(
            attemptId: "h5-mock-001", trustedHTTPSOrigin: origin, pinnedTestCADER: Data(),
            btcb2CheckpointHeight: 101, btcb2ChainInstanceId: btcb2Hash, btcChainInstanceId: btcHash,
            disposableOperatorUsername: "disposable_op", disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr, localKnotsRPCPort: 28443
        ))

        // 2. Valid manifest composes real WalletAuthCoordinator + CoreWalletAuthSessionProvider + restricted RPC
        // (zero network/node launch; unauthenticated session fails closed!)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("h5-comp-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let manifest = try H5SanitizedManifestContext(
            attemptId: "h5-mock-001", trustedHTTPSOrigin: origin, pinnedTestCADER: Data([0x30, 0x82, 0x01, 0x00]),
            btcb2CheckpointHeight: 101, btcb2ChainInstanceId: btcb2Hash, btcChainInstanceId: btcHash,
            disposableOperatorUsername: "disposable_op", disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr, localKnotsRPCPort: 28443
        )
        let offlineCfg = URLSessionConfiguration.ephemeral
        offlineCfg.protocolClasses = [SentinelExchangeOptInHostCoordinator.OfflineFailClosedURLProtocol.self]
        let comp = try H5DisposableNativeTestHostComposition(
            manifest: manifest,
            disposableDataDirectory: tmpDir,
            disposableRPCUser: "u",
            disposableRPCPassword: "p",
            customExchangeURLSession: URLSession(configuration: offlineCfg),
            customRPCURLSession: URLSession(configuration: offlineCfg)
        )
        XCTAssertTrue(comp.rpcClient.isBroadcastRestricted)
        let activeSession = await comp.sessionProvider.currentActiveSession()
        XCTAssertNil(activeSession, "Unauthenticated real WalletAuthCoordinator must return nil session fail-closed")
    }
}
