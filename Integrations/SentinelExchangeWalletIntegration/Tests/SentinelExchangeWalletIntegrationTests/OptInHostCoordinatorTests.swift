import XCTest
import Foundation
import CryptoKit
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

    // MARK: - W1: Disposable H5 Manifest Loader, Startup-Denial & Real Public Construction Precheck (`INT-04YW`)

    private func generateEphemeralTestCADER(in dir: URL) throws -> (url: URL, data: Data, sha256Hex: String) {
        let keyURL = dir.appendingPathComponent("test_ca.key")
        let derURL = dir.appendingPathComponent("test_ca.der")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        proc.arguments = [
            "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
            "-nodes", "-keyout", keyURL.path, "-out", derURL.path, "-outform", "DER",
            "-days", "1", "-subj", "/CN=SentinelH5UnitTestCA"
        ]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "openssl must generate valid ephemeral DER X.509 test CA")
        let data = try Data(contentsOf: derURL)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return (derURL, data, sha)
    }

    func testH5DisposableNativeTestHostCompositionFailsClosedOnMissingAuthoritativeContextAndPreservesGuards() async throws {
        let btcb2Hash = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
        let btcHash = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
        let origin = "https://localhost:18443"
        let addr = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("h5-int04yw-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let ca = try generateEphemeralTestCADER(in: tmpDir)

        // 1. Missing pinned test CA DER rejected fail-closed
        XCTAssertThrowsError(try H5SanitizedManifestContext(
            attemptId: "h5-mock-001", trustedHTTPSOrigin: origin, pinnedTestCADER: Data(),
            btcb2CheckpointHeight: 101, btcb2ChainInstanceId: btcb2Hash, btcChainInstanceId: btcHash,
            disposableOperatorUsername: "disposable_op", disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr, localKnotsRPCPort: 28743
        ))

        // 2. Non-exact origin rejected fail-closed
        XCTAssertThrowsError(try H5SanitizedManifestContext(
            attemptId: "h5-mock-001", trustedHTTPSOrigin: "https://localhost:18444", pinnedTestCADER: ca.data,
            btcb2CheckpointHeight: 101, btcb2ChainInstanceId: btcb2Hash, btcChainInstanceId: btcHash,
            disposableOperatorUsername: "disposable_op", disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr, localKnotsRPCPort: 28743
        ))

        // 3. Exchange reserved observer ports (28643-28646) rejected fail-closed
        for reservedPort in 28643...28646 {
            XCTAssertThrowsError(try H5SanitizedManifestContext(
                attemptId: "h5-mock-001", trustedHTTPSOrigin: origin, pinnedTestCADER: ca.data,
                btcb2CheckpointHeight: 101, btcb2ChainInstanceId: btcb2Hash, btcChainInstanceId: btcHash,
                disposableOperatorUsername: "disposable_op", disposableWalletName: "disposable_wallet",
                disposableWalletAddress: addr, localKnotsRPCPort: reservedPort
            ))
        }

        // 4. Invalid non-X.509 DER bytes rejected fail-closed by H5DisposableNativeTestHostComposition (no bypass)
        let bogusDERManifest = try H5SanitizedManifestContext(
            architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
            attemptId: "h5-mock-001", trustedHTTPSOrigin: origin, pinnedTestCADER: Data([0x30, 0x82, 0x01, 0x00]),
            btcb2CheckpointHeight: 101, btcb2ChainInstanceId: btcb2Hash, btcChainInstanceId: btcHash,
            disposableOperatorUsername: "disposable_op", disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr, localKnotsRPCPort: 28743
        )
        XCTAssertThrowsError(try H5DisposableNativeTestHostComposition(
            manifest: bogusDERManifest,
            disposableDataDirectory: tmpDir.appendingPathComponent("bogus"),
            disposableRPCUser: "u",
            disposableRPCPassword: "p"
        ))

        // 5. H5ExchangeSanitizedManifestLoader verifies exact Exchange int03r-dual-ledger-regtest-manifest-v1 schema + hashes
        func makeManifestJSON(
            authoritative: Bool = false,
            liveFixtureRole: String = "maker_only_synthetic",
            btcHeight: Int = 101,
            btcPeer: String = "127.0.0.1:28646",
            knotsSubversion: String = "/Satoshi:29.4.3/Knots:20260508/",
            coreSubversion: String = "/Satoshi:30.5.0/"
        ) -> Data {
            let s = """
            {
              "manifest_id": "int03r-dual-ledger-regtest-manifest-v1",
              "attempt_id": "h5-mock-001",
              "scope": "REGTEST_FIXTURE_ONLY",
              "live_fixture_role": "\(liveFixtureRole)",
              "authoritative": \(authoritative ? "true" : "false"),
              "proof_profile_ratified": false,
              "trading_enabled": false,
              "exchange_origin": "https://localhost:18443",
              "distinct_checkpoints_verified": true,
              "ledgers": {
                "BTCB2": {
                  "chain_id": "BTCB2",
                  "network": "regtest",
                  "checkpoint_height": 101,
                  "chain_instance_id": "\(btcb2Hash)",
                  "observer_subversion": "\(knotsSubversion)",
                  "observer_verified_via_rpc": true,
                  "p2p_peer": "127.0.0.1:28644"
                },
                "BTC": {
                  "chain_id": "BTC",
                  "network": "regtest",
                  "checkpoint_height": \(btcHeight),
                  "chain_instance_id": "\(btcHash)",
                  "observer_subversion": "\(coreSubversion)",
                  "distinct_bitcoin_core_binary": true,
                  "observer_verified_via_rpc": true,
                  "p2p_peer": "\(btcPeer)"
                }
              }
            }
            """
            return Data(s.utf8)
        }

        let validManifestData = makeManifestJSON()
        let validManifestURL = tmpDir.appendingPathComponent("manifest.json")
        try validManifestData.write(to: validManifestURL)
        let validManifestSHA = SHA256.hash(data: validManifestData).map { String(format: "%02x", $0) }.joined()

        // 5a. Missing / malformed Architect H5 release ID -> denied fail-closed
        XCTAssertThrowsError(try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: "",
            expectedAttemptId: "h5-mock-001",
            manifestURL: validManifestURL,
            expectedManifestSHA256Hex: validManifestSHA,
            caDERURL: ca.url,
            expectedCADERSHA256Hex: ca.sha256Hex,
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        ))

        // 5b. Manifest SHA-256 mismatch -> denied fail-closed
        XCTAssertThrowsError(try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
            expectedAttemptId: "h5-mock-001",
            manifestURL: validManifestURL,
            expectedManifestSHA256Hex: String(repeating: "0", count: 64),
            caDERURL: ca.url,
            expectedCADERSHA256Hex: ca.sha256Hex,
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        ))

        // 5c. CA DER SHA-256 mismatch -> denied fail-closed
        XCTAssertThrowsError(try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
            expectedAttemptId: "h5-mock-001",
            manifestURL: validManifestURL,
            expectedManifestSHA256Hex: validManifestSHA,
            caDERURL: ca.url,
            expectedCADERSHA256Hex: String(repeating: "f", count: 64),
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        ))

        // 5d. authoritative=true -> denied fail-closed
        let badAuthData = makeManifestJSON(authoritative: true)
        let badAuthURL = tmpDir.appendingPathComponent("manifest_bad_auth.json")
        try badAuthData.write(to: badAuthURL)
        let badAuthSHA = SHA256.hash(data: badAuthData).map { String(format: "%02x", $0) }.joined()
        XCTAssertThrowsError(try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
            expectedAttemptId: "h5-mock-001",
            manifestURL: badAuthURL,
            expectedManifestSHA256Hex: badAuthSHA,
            caDERURL: ca.url,
            expectedCADERSHA256Hex: ca.sha256Hex,
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        ))

        // 5e. Wrong observer subversion -> denied fail-closed
        let badSubverData = makeManifestJSON(coreSubversion: "/Satoshi:29.4.3/Knots:20260508/")
        let badSubverURL = tmpDir.appendingPathComponent("manifest_bad_subver.json")
        try badSubverData.write(to: badSubverURL)
        let badSubverSHA = SHA256.hash(data: badSubverData).map { String(format: "%02x", $0) }.joined()
        XCTAssertThrowsError(try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
            expectedAttemptId: "h5-mock-001",
            manifestURL: badSubverURL,
            expectedManifestSHA256Hex: badSubverSHA,
            caDERURL: ca.url,
            expectedCADERSHA256Hex: ca.sha256Hex,
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        ))

        // 5f. Wrong live_fixture_role, wrong BTC height (!= 101), or wrong p2p_peer -> denied fail-closed (`INT-04AAW` W2)
        for (tag, badData) in [
            ("role", makeManifestJSON(liveFixtureRole: "taker_live")),
            ("height", makeManifestJSON(btcHeight: 102)),
            ("peer", makeManifestJSON(btcPeer: "127.0.0.1:28699"))
        ] {
            let badURL = tmpDir.appendingPathComponent("manifest_bad_\(tag).json")
            try badData.write(to: badURL)
            let badSHA = SHA256.hash(data: badData).map { String(format: "%02x", $0) }.joined()
            XCTAssertThrowsError(try H5ExchangeSanitizedManifestLoader.loadAndVerify(
                architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
                expectedAttemptId: "h5-mock-001",
                manifestURL: badURL,
                expectedManifestSHA256Hex: badSHA,
                caDERURL: ca.url,
                expectedCADERSHA256Hex: ca.sha256Hex,
                disposableOperatorUsername: "disposable_op",
                disposableWalletName: "disposable_wallet",
                disposableWalletAddress: addr,
                localKnotsRPCPort: 28743
            ), "Expected manifest with bad \(tag) to fail closed")
        }

        // 6. Public H5DisposableNativeTestHostComposition fails closed when dedicated non-production Keychain Access Group entitlement is absent (`INT-04ABW` W2);
        //    internal test init with isolated AuthCredentialStore constructs cleanly with zero network/node/proof.
        let verifiedManifest = try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: "MSG:architect-h5-release-test",
            expectedAttemptId: "h5-mock-001",
            manifestURL: validManifestURL,
            expectedManifestSHA256Hex: validManifestSHA,
            caDERURL: ca.url,
            expectedCADERSHA256Hex: ca.sha256Hex,
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        )
        XCTAssertThrowsError(try H5DisposableNativeTestHostComposition(
            manifest: verifiedManifest,
            disposableDataDirectory: tmpDir.appendingPathComponent("unentitled_public"),
            disposableRPCUser: "u",
            disposableRPCPassword: "p"
        )) { err in
            guard case .insecureTransport = err as? WalletLinkError else {
                return XCTFail("Expected insecureTransport when dedicated non-production Keychain entitlement absent, got \(err)")
            }
        }
        let dummyStore = InMemoryIsolatedAuthStore()
        let comp = try H5DisposableNativeTestHostComposition(
            manifest: verifiedManifest,
            disposableDataDirectory: tmpDir.appendingPathComponent("valid_disposable"),
            disposableRPCUser: "u",
            disposableRPCPassword: "p",
            customCredentialStore: dummyStore,
            customExchangeURLSession: nil,
            customRPCURLSession: nil
        )
        XCTAssertEqual(comp.manifest.architectH5ReleaseMsgId, "MSG:architect-h5-release-test")
        XCTAssertTrue(comp.rpcClient.isBroadcastRestricted)
        let activeSession = await comp.sessionProvider.currentActiveSession()
        XCTAssertNil(activeSession, "Unauthenticated real WalletAuthCoordinator must return nil session fail-closed")
    }

    private final class InMemoryIsolatedAuthStore: AuthCredentialStore, @unchecked Sendable {
        private let lock = NSLock()
        var totp: [String: String] = [:]
        var passwords: [String: String] = [:]
        var failTOTPSave = false
        var failTOTPLoad = false
        func saveTOTPSecret(_ secretBase32: String, username: String) throws {
            lock.lock(); defer { lock.unlock() }
            if failTOTPSave { throw KeychainError.unexpectedStatus(errSecMissingEntitlement) }
            totp[username.lowercased()] = secretBase32
        }
        func loadTOTPSecret(username: String) throws -> String {
            lock.lock(); defer { lock.unlock() }
            if failTOTPLoad { throw KeychainError.itemNotFound }
            guard let v = totp[username.lowercased()] else { throw KeychainError.itemNotFound }
            return v
        }
        func deleteTOTPSecret(username: String) throws {
            lock.lock(); defer { lock.unlock() }
            totp.removeValue(forKey: username.lowercased())
        }
        func saveOperatorPassword(_ password: String, username: String) throws {
            lock.lock(); defer { lock.unlock() }
            passwords[username.lowercased()] = password
        }
        func loadOperatorPassword(username: String) throws -> String {
            lock.lock(); defer { lock.unlock() }
            guard let v = passwords[username.lowercased()] else { throw KeychainError.itemNotFound }
            return v
        }
        func deleteOperatorPassword(username: String) throws {
            lock.lock(); defer { lock.unlock() }
            passwords.removeValue(forKey: username.lowercased())
        }
    }

    // MARK: - INT-04ABW W2: Same Controller First-Run Isolated Enrollment -> Login -> Fresh Verify -> Cleanup & Failure Isolation

    @MainActor
    func testH5ControllerFirstRunEnrollmentLoginFreshVerifyCleanupAndDenyIsolation() async throws {
        let btcb2Hash = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
        let btcHash = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
        let origin = "https://localhost:18443"
        let addr = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("h5-abw-ctrl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let ca = try generateEphemeralTestCADER(in: tmpDir)
        let manifest = try H5SanitizedManifestContext(
            architectH5ReleaseMsgId: "MSG:arch-rel-abw",
            h3PassMsgId: "MSG:h3-pass-abw",
            attemptId: "h5-abw-001",
            trustedHTTPSOrigin: origin,
            pinnedTestCADER: ca.data,
            btcb2CheckpointHeight: 101,
            btcb2ChainInstanceId: btcb2Hash,
            btcChainInstanceId: btcHash,
            disposableOperatorUsername: "disposable_op",
            disposableWalletName: "disposable_wallet",
            disposableWalletAddress: addr,
            localKnotsRPCPort: 28743
        )
        let freshRoot = tmpDir.appendingPathComponent("fresh_disposable_root")
        try FileManager.default.createDirectory(at: freshRoot, withIntermediateDirectories: true)

        let offlineCfg = URLSessionConfiguration.ephemeral
        offlineCfg.protocolClasses = [SentinelExchangeOptInHostCoordinator.OfflineFailClosedURLProtocol.self]
        let isolatedStore = InMemoryIsolatedAuthStore()
        let comp = try H5DisposableNativeTestHostComposition(
            manifest: manifest,
            disposableDataDirectory: freshRoot,
            disposableRPCUser: "u",
            disposableRPCPassword: "p",
            customCredentialStore: isolatedStore,
            customExchangeURLSession: URLSession(configuration: offlineCfg),
            customRPCURLSession: URLSession(configuration: offlineCfg)
        )

        let controller = H5DisposableHostController(composition: comp)
        await controller.refreshDurableAuthState()
        XCTAssertEqual(controller.durableAuthState, .pristineUnenrolled)

        // 1. Write failure on isolated store MUST NOT falsely enroll!
        let prov = try await controller.beginFirstRunEnrollment()
        let t0: TimeInterval = Date().timeIntervalSince1970
        let totp0 = WalletAuthCoordinator.generateTOTP(secret: prov.secretBase32, time: t0)
        isolatedStore.failTOTPSave = true
        do {
            try await controller.completeFirstRunEnrollment(password: "DisposablePass123!@#", totpCode: totp0)
            XCTFail("Expected isolated store TOTP write failure to block enrollment")
        } catch {}
        XCTAssertEqual(controller.durableAuthState, .pristineUnenrolled)
        XCTAssertFalse(controller.isAuthenticated)

        // 2. Real enrollment on isolated store succeeds & opens authenticated session
        isolatedStore.failTOTPSave = false
        try await controller.completeFirstRunEnrollment(password: "DisposablePass123!@#", totpCode: totp0)
        XCTAssertTrue(controller.isAuthenticated)
        if case .enrolled(let users) = controller.durableAuthState {
            XCTAssertEqual(users, ["disposable_op"])
        } else {
            XCTFail("Expected .enrolled state after first-run enrollment")
        }

        // 3. Logout clears session; wrong-namespace/missing-store load fails closed without default fallback
        await controller.logout()
        XCTAssertFalse(controller.isAuthenticated)
        isolatedStore.failTOTPLoad = true
        let t1 = t0 + 60
        let totp1 = WalletAuthCoordinator.generateTOTP(secret: prov.secretBase32, time: t1)
        do {
            try await controller.login(password: "DisposablePass123!@#", totpCode: totp1, time: t1)
            XCTFail("Expected wrong-namespace/missing store read to deny login fail-closed")
        } catch {}
        XCTAssertFalse(controller.isAuthenticated)

        // 4. Valid login -> fresh credential verification -> cleanup purges isolated store back to pristine
        isolatedStore.failTOTPLoad = false
        try await controller.login(password: "DisposablePass123!@#", totpCode: totp1, time: t1)
        XCTAssertTrue(controller.isAuthenticated)

        let t2 = t0 + 120
        let totp2 = WalletAuthCoordinator.generateTOTP(secret: prov.secretBase32, time: t2)
        try await controller.verifyFreshOperatorCredentials(password: "DisposablePass123!@#", totpOrRecoveryCode: totp2, time: t2)

        try await controller.cleanupDisposableOperatorAccount()
        XCTAssertFalse(controller.isAuthenticated)
        XCTAssertEqual(controller.durableAuthState, .pristineUnenrolled)
        XCTAssertTrue(isolatedStore.totp.isEmpty)
        XCTAssertTrue(isolatedStore.passwords.isEmpty)
    }

    // MARK: - INT-04ZW W1: Same H5 UI Controller Action Flow (start -> status -> display -> confirm -> proof; cancel/mismatch/logout -> zero proof)

    @MainActor
    func testH5DisposableHostControllerEndToEndUIActionFlowAndInvalidations() async throws {
        let btcb2Hash = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
        let btcHash = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
        let origin = "https://localhost:18443"
        let addr = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"
        let nowMs: Int64 = 1_760_000_000_000
        let expiresAtMs: Int64 = nowMs + 120_000

        let ch1 = WalletLinkChallenge(
            protocolId: WalletLinkConstants.protocolId, operation: WalletLinkConstants.operationAddressProve,
            pairingId: "pair_int03_synth_0001", requestId: "req_ui_001", origin: origin,
            accountRef: "acctref_maker_synth_0001", chainId: WalletLinkConstants.supportedChainId,
            network: WalletLinkConstants.supportedNetwork, chainInstanceId: btcb2Hash,
            walletAddress: addr, nonce: "nonce_ui_001", expiresAtMs: expiresAtMs
        )
        let ch2 = WalletLinkChallenge(
            protocolId: WalletLinkConstants.protocolId, operation: WalletLinkConstants.operationAddressProve,
            pairingId: "pair_int03_synth_0001", requestId: "req_ui_002", origin: origin,
            accountRef: "acctref_maker_synth_0001", chainId: WalletLinkConstants.supportedChainId,
            network: WalletLinkConstants.supportedNetwork, chainInstanceId: btcb2Hash,
            walletAddress: addr, nonce: "nonce_ui_002", expiresAtMs: expiresAtMs
        )

        final class UICtrlMockExchangeProtocol: URLProtocol {
            nonisolated(unsafe) static var pathsCalled: [String] = []
            nonisolated(unsafe) static var challengeJSON: [String: Any] = [:]
            nonisolated(unsafe) static var signingMessage: String = ""
            nonisolated(unsafe) static var currentRequestId: String = ""
            nonisolated(unsafe) static var expiresAtMs: Int64 = 0
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let path = request.url?.path ?? ""
                Self.pathsCalled.append(path)
                let payload: Data
                switch path {
                case "/api/v1/wallet-link/start":
                    payload = try! JSONSerialization.data(withJSONObject: [
                        "protocol": "sentinel-wallet-link/v1",
                        "pairing_id": "pair_int03_synth_0001",
                        "device_credential": "devcred_ui_mock_001",
                        "verification_code": "K9M2-P4Q7",
                        "expires_at_ms": Self.expiresAtMs,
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
                        "expires_at_ms": Self.expiresAtMs,
                        "account_ref": "acctref_maker_synth_0001",
                        "challenge": Self.challengeJSON,
                        "signing_message": Self.signingMessage
                    ])
                case "/api/v1/wallet-link/proof":
                    payload = try! JSONSerialization.data(withJSONObject: [
                        "pairing_id": "pair_int03_synth_0001",
                        "request_id": Self.currentRequestId,
                        "address": "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080",
                        "sig_scheme": "bip322-simple-p2wpkh-v0",
                        "proof_b64": "AkgwRQIhANbU3VEfXHAakSYhdOsyl7l7Zwdc+Dsvzp206e6iIQ4yAiBwCHrqTOMH6Ht16uyZ4gMeUzQjIUf0SLPoa/okjX6pJQEhA081W9y3zAr3KO88zrlhXZBoS7Wyyl+FmrDwtwQHWHGq",
                        "status": "proof_pending",
                        "trading_enabled": false,
                        "verified": false,
                        "gate_status": "UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE"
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

        final class UICtrlMockRPCProtocol: URLProtocol {
            nonisolated(unsafe) static var methods: [String] = []
            nonisolated(unsafe) static var checkpointHash: String = ""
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
                let res: Any
                switch method {
                case "getblockchaininfo":
                    res = ["chain": "regtest", "blocks": 105, "headers": 105, "bestblockhash": Self.checkpointHash, "verificationprogress": 1.0, "initialblockdownload": false, "pruned": false]
                case "getblockhash":
                    res = ((params.first as? Int ?? 0) == 0) ? WalletLinkConstants.canonicalRegtestGenesisHash : Self.checkpointHash
                case "getaddressinfo":
                    res = ["address": params.first as? String ?? "", "ismine": true, "iswitness": true, "witness_version": 0]
                case "signmessage":
                    res = "AkgwRQIhANbU3VEfXHAakSYhdOsyl7l7Zwdc+Dsvzp206e6iIQ4yAiBwCHrqTOMH6Ht16uyZ4gMeUzQjIUf0SLPoa/okjX6pJQEhA081W9y3zAr3KO88zrlhXZBoS7Wyyl+FmrDwtwQHWHGq"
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

        func challengeDict(_ c: WalletLinkChallenge) -> [String: Any] {
            [
                "protocol": c.protocolId, "operation": c.operation, "pairing_id": c.pairingId,
                "request_id": c.requestId, "origin": c.origin, "account_ref": c.accountRef,
                "chain_id": c.chainId, "network": c.network, "chain_instance_id": c.chainInstanceId,
                "wallet_address": c.walletAddress, "nonce": c.nonce, "expires_at_ms": c.expiresAtMs,
                "purpose": c.purpose, "scope": c.scope
            ]
        }

        UICtrlMockExchangeProtocol.pathsCalled = []
        UICtrlMockExchangeProtocol.expiresAtMs = expiresAtMs
        UICtrlMockExchangeProtocol.challengeJSON = challengeDict(ch1)
        UICtrlMockExchangeProtocol.currentRequestId = ch1.requestId
        UICtrlMockExchangeProtocol.signingMessage = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: ch1)

        UICtrlMockRPCProtocol.methods = []
        UICtrlMockRPCProtocol.checkpointHash = btcb2Hash

        let exchCfg = URLSessionConfiguration.ephemeral
        exchCfg.protocolClasses = [UICtrlMockExchangeProtocol.self]
        let rpcCfg = URLSessionConfiguration.ephemeral
        rpcCfg.protocolClasses = [UICtrlMockRPCProtocol.self]

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("int04zw-ui-ctrl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = try WalletLinkPairingStore(storageDirectory: tmpDir)
        let client = try WalletLinkClient(trustedOrigins: [origin], urlSession: URLSession(configuration: exchCfg))
        let rpc = BitcoinRPCClient(host: "127.0.0.1", port: 28743, user: "u", password: "p", urlSession: URLSession(configuration: rpcCfg), isBroadcastRestricted: true)
        let cp = try WalletLinkChainCheckpoint(checkpointHeight: 101, chainInstanceId: btcb2Hash)

        final class MutableSessionBox: @unchecked Sendable {
            var session: WalletAuthCapability?
            init(_ session: WalletAuthCapability?) { self.session = session }
        }
        let sessionBox = MutableSessionBox(WalletAuthCapability(username: "alice", expiresAt: Date(timeIntervalSince1970: Double(nowMs + 300_000) / 1000.0)))
        let sessionProvider = MockSessionProvider { sessionBox.session }

        let proofService = WalletOwnershipProofService(
            rpcClient: rpc, checkpoint: cp,
            authorizer: MockAuthorizer { _ in true },
            sessionProvider: sessionProvider,
            clock: { nowMs }
        )
        let coordinator = SentinelExchangeOptInHostCoordinator(
            trustedOrigin: origin, ownerUsername: "alice", walletName: "regtest_wallet",
            selectedAddress: addr, checkpointHeight: 101, btcb2ChainInstanceId: btcb2Hash,
            client: client, pairingStore: store, proofService: proofService,
            sessionProvider: sessionProvider, clock: { nowMs }
        )

        // Exercise the EXACT SAME UI controller used by SentinelExchangeH5DisposableHostApp!
        let controller = H5DisposableHostController(
            hostCoordinator: coordinator,
            sessionProvider: sessionProvider,
            btcChainInstanceId: btcHash,
            clock: { nowMs }
        )

        // 1. startPairing -> activeRecord populated, no challenge displayed, not auto-confirmed
        let started = try await controller.startPairing()
        XCTAssertEqual(started.pairingId, "pair_int03_synth_0001")
        XCTAssertNil(controller.displayedChallenge)
        XCTAssertFalse(controller.userConfirmedNonSpending)

        // 2. refreshStatus -> validates & displays exact challenge fields; NEVER auto-confirmed!
        _ = try await controller.refreshStatus()
        XCTAssertEqual(controller.displayedChallenge, ch1)
        XCTAssertEqual(controller.displayedChallenge?.origin, origin)
        XCTAssertEqual(controller.displayedChallenge?.accountRef, "acctref_maker_synth_0001")
        XCTAssertEqual(controller.displayedChallenge?.walletAddress, addr)
        XCTAssertEqual(controller.displayedChallenge?.chainInstanceId, btcb2Hash)
        XCTAssertFalse(controller.userConfirmedNonSpending)
        XCTAssertNil(controller.displayedSnapshot)

        // 3. Attempting approveAndProve BEFORE explicit user confirmation -> fails closed with ZERO RPC/proof calls
        UICtrlMockRPCProtocol.methods = []
        do {
            _ = try await controller.approveAndProve(walletPassphrase: "pass")
            XCTFail("Expected unconfirmed approveAndProve to fail closed")
        } catch let err as WalletLinkError {
            guard case .staleAuthorityRejected = err else { return XCTFail("Expected staleAuthorityRejected, got \(err)") }
        }
        XCTAssertTrue(UICtrlMockRPCProtocol.methods.isEmpty, "Unconfirmed UI action must make ZERO RPC calls")

        // 4. Operator cancels displayed challenge -> clears challenge/snapshot/toggle -> approveAndProve fails with ZERO RPC
        controller.userConfirmedNonSpending = true
        _ = try await controller.confirmDisplayedChallengeNonSpending()
        XCTAssertNotNil(controller.displayedSnapshot)
        controller.cancelDisplayedChallenge()
        XCTAssertNil(controller.displayedChallenge)
        XCTAssertNil(controller.displayedSnapshot)
        XCTAssertFalse(controller.userConfirmedNonSpending)
        UICtrlMockRPCProtocol.methods = []
        do {
            _ = try await controller.approveAndProve(walletPassphrase: "pass")
            XCTFail("Expected canceled challenge to block approveAndProve")
        } catch {}
        XCTAssertTrue(UICtrlMockRPCProtocol.methods.isEmpty)

        // 5. Refresh restores ch1; operator confirms ch1; Exchange rotates to ch2 on refresh -> prior confirmation invalidated!
        _ = try await controller.refreshStatus()
        controller.userConfirmedNonSpending = true
        _ = try await controller.confirmDisplayedChallengeNonSpending()
        XCTAssertEqual(controller.displayedSnapshot?.requestId, "req_ui_001")

        UICtrlMockExchangeProtocol.challengeJSON = challengeDict(ch2)
        UICtrlMockExchangeProtocol.currentRequestId = ch2.requestId
        UICtrlMockExchangeProtocol.signingMessage = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(nil, against: ch2)
        _ = try await controller.refreshStatus()
        XCTAssertEqual(controller.displayedChallenge?.requestId, "req_ui_002")
        XCTAssertFalse(controller.userConfirmedNonSpending, "Challenge rotation on refresh must clear user confirmation")
        XCTAssertNil(controller.displayedSnapshot, "Challenge rotation on refresh must clear prior snapshot")

        // 6. Logout clears displayed challenge and blocks approveAndProve with ZERO RPC
        await controller.logout()
        sessionBox.session = nil
        XCTAssertNil(controller.displayedChallenge)
        XCTAssertFalse(controller.isAuthenticated)
        UICtrlMockRPCProtocol.methods = []
        do {
            _ = try await controller.approveAndProve(walletPassphrase: "pass")
            XCTFail("Expected logged-out session to block approveAndProve")
        } catch let err as WalletLinkError {
            guard case .unauthenticated = err else { return XCTFail("Expected unauthenticated, got \(err)") }
        }
        XCTAssertTrue(UICtrlMockRPCProtocol.methods.isEmpty)

        // 7. Fresh session -> refresh -> explicit user confirmation -> confirmDisplayedChallengeNonSpending ->
        //    overlapping concurrent approveAndProve calls: ONLY ONE succeeds, second fails closed BEFORE first await!
        sessionBox.session = WalletAuthCapability(username: "alice", expiresAt: Date(timeIntervalSince1970: Double(nowMs + 300_000) / 1000.0))
        _ = try await controller.refreshStatus()
        XCTAssertEqual(controller.displayedChallenge?.requestId, "req_ui_002")
        controller.userConfirmedNonSpending = true
        let snap = try await controller.confirmDisplayedChallengeNonSpending()
        XCTAssertEqual(snap.requestId, "req_ui_002")

        UICtrlMockExchangeProtocol.pathsCalled = []
        let firstTask = Task { @MainActor in
            try await controller.approveAndProve(walletPassphrase: "pass")
        }
        let secondTask = Task { @MainActor in
            try await controller.approveAndProve(walletPassphrase: "pass")
        }
        let (provedRec, artifact) = try await firstTask.value
        do {
            _ = try await secondTask.value
            XCTFail("Expected overlapping second approveAndProve call to fail closed without reusing snapshot")
        } catch let err as WalletLinkError {
            guard case .staleAuthorityRejected = err else { return XCTFail("Expected staleAuthorityRejected, got \(err)") }
        }
        XCTAssertEqual(provedRec.state, .proofPending)
        XCTAssertEqual(provedRec.verificationStatus, .unverifiedNoTrading)
        XCTAssertEqual(artifact.requestId, "req_ui_002")
        XCTAssertEqual(UICtrlMockExchangeProtocol.pathsCalled.filter { $0 == "/api/v1/wallet-link/proof" }.count, 1)
        XCTAssertFalse(controller.userConfirmedNonSpending, "Confirmation toggle must reset before/after proof")
        XCTAssertNil(controller.displayedSnapshot, "Snapshot must be consumed before/after proof")
    }

    // MARK: - INT-04ZW W2: Launch Admission Descriptor, Executable SHA-256, Path Isolation & Atomic Single-Attempt Consumption

    func testH5LaunchAdmissionGateEnforcesDescriptorExecutableDigestPathIsolationAndSingleAttempt() throws {
        let btcb2Hash = "012a6e4b619c09c2f62ea2f63e3f01ebaf5485e14d5b362d3af71cdb1167ba5b"
        let btcHash = "4d1575b0b783f1c09420405a2b986a36a2d04e4c182ade2b506a117533d1ff39"
        let addr = "bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080"

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("h5-int04zw-admit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let ca = try generateEphemeralTestCADER(in: tmpDir)
        let fakeExecURL = tmpDir.appendingPathComponent("SentinelExchangeH5DisposableHost")
        let fakeExecData = Data("fake-executable-bytes-int04zw".utf8)
        try fakeExecData.write(to: fakeExecURL)
        let execSHA = SHA256.hash(data: fakeExecData).map { String(format: "%02x", $0) }.joined()

        let manifestJSON = """
        {
          "manifest_id": "int03r-dual-ledger-regtest-manifest-v1",
          "attempt_id": "h5-single-001",
          "scope": "REGTEST_FIXTURE_ONLY",
          "live_fixture_role": "maker_only_synthetic",
          "authoritative": false,
          "proof_profile_ratified": false,
          "trading_enabled": false,
          "exchange_origin": "https://localhost:18443",
          "distinct_checkpoints_verified": true,
          "ledgers": {
            "BTCB2": {
              "chain_id": "BTCB2",
              "network": "regtest",
              "checkpoint_height": 101,
              "chain_instance_id": "\(btcb2Hash)",
              "observer_subversion": "/Satoshi:29.4.3/Knots:20260508/",
              "observer_verified_via_rpc": true,
              "p2p_peer": "127.0.0.1:28644"
            },
            "BTC": {
              "chain_id": "BTC",
              "network": "regtest",
              "checkpoint_height": 101,
              "chain_instance_id": "\(btcHash)",
              "observer_subversion": "/Satoshi:30.5.0/",
              "distinct_bitcoin_core_binary": true,
              "observer_verified_via_rpc": true,
              "p2p_peer": "127.0.0.1:28646"
            }
          }
        }
        """
        let manifestData = Data(manifestJSON.utf8)
        let manifestURL = tmpDir.appendingPathComponent("manifest.json")
        try manifestData.write(to: manifestURL)
        let manifestSHA = SHA256.hash(data: manifestData).map { String(format: "%02x", $0) }.joined()

        let ledgerDir = tmpDir.appendingPathComponent("canonical_attempt_registry")
        let freshRoot = tmpDir.appendingPathComponent("fresh_root_1")

        func writeDescriptor(
            name: String,
            scmAttested: Bool = true,
            registryPath: String = ledgerDir.path,
            execHash: String = execSHA,
            disposableRoot: String = freshRoot.path,
            p2pPort: Int = 28744,
            extraField: String = "",
            mode: Int = 0o600
        ) throws -> URL {
            let body = """
            {
              "schema_version": "sentinel-h5-local-release-descriptor-v1",
              "scm_readback_attested_by_operator": \(scmAttested ? "true" : "false"),
              "h3_pass_msg_id": "MSG:h3-pass-canonical-001",
              "architect_release_msg_id": "MSG:arch-h5-release-canonical-001",
              "attempt_id": "h5-single-001",
              "canonical_attempt_registry_path": "\(registryPath)",
              "expected_exchange_commit": "3ff1c9811547c457c53fbe6ce68af497b571e79c",
              "expected_wallet_commit": "2096acb7868d1c110052e7a8adc08b87499994e4",
              "expected_executable_sha256": "\(execHash)",
              "manifest_path": "\(manifestURL.path)",
              "manifest_sha256": "\(manifestSHA)",
              "ca_der_path": "\(ca.url.path)",
              "ca_der_sha256": "\(ca.sha256Hex)",
              "approved_disposable_root": "\(disposableRoot)",
              "expected_btcb2_checkpoint_height": 101,
              "expected_btcb2_chain_instance_id": "\(btcb2Hash)",
              "expected_btc_chain_instance_id": "\(btcHash)",
              "wallet_rpc_port": 28743,
              "wallet_p2p_port": \(p2pPort),
              "disposable_operator_username": "disposable_op",
              "disposable_wallet_name": "disposable_wallet",
              "disposable_wallet_address": "\(addr)"\(extraField)
            }
            """
            let url = tmpDir.appendingPathComponent(name)
            try Data(body.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            return url
        }

        // 1. Non-0600 descriptor rejected fail-closed
        let worldReadable = try writeDescriptor(name: "desc_0644.json", mode: 0o644)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: worldReadable, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 2. Unknown/secret key in descriptor rejected fail-closed
        let withSecret = try writeDescriptor(name: "desc_secret.json", extraField: ", \"rpc_password\": \"nope\"")
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: withSecret, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 3. scm_readback_attested_by_operator=false rejected fail-closed
        let unattested = try writeDescriptor(name: "desc_unattested.json", scmAttested: false)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: unattested, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 3b. Altered attempt registry directory rejected fail-closed (`INT-04AAW` W2)
        let altLedgerDir = tmpDir.appendingPathComponent("alternate_registry_bypass")
        let alteredRegistry = try writeDescriptor(name: "desc_altreg.json", registryPath: altLedgerDir.path)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: alteredRegistry, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 4. Executable SHA-256 mismatch rejected fail-closed
        let badExec = try writeDescriptor(name: "desc_badexec.json", execHash: String(repeating: "a", count: 64))
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: badExec, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 5. Production path or symlink rejected fail-closed
        let prodDesc = try writeDescriptor(name: "desc_prod.json", disposableRoot: "/Users/computer/Library/Application Support/NodePocketBTCB2")
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: prodDesc, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))
        let symlinkRoot = tmpDir.appendingPathComponent("symlink_root")
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: tmpDir)
        let symDesc = try writeDescriptor(name: "desc_sym.json", disposableRoot: symlinkRoot.appendingPathComponent("sub").path)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: symDesc, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 6. P2P port overlapping Exchange reserved range (28643-28646) rejected fail-closed
        let badPortDesc = try writeDescriptor(name: "desc_badport.json", p2pPort: 28644)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: badPortDesc, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        ))

        // 7. Non-0600 RPC credential file rejected fail-closed; valid 0600 loads user:pass cleanly
        let badCredsURL = tmpDir.appendingPathComponent("rpc_0644.cookie")
        try Data("disposable_u:disposable_p\n".utf8).write(to: badCredsURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: badCredsURL.path)
        XCTAssertThrowsError(try H5RPCCredentialLoader.loadFromProtectedFile(at: badCredsURL))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: badCredsURL.path)
        let creds = try H5RPCCredentialLoader.loadFromProtectedFile(at: badCredsURL)
        XCTAssertEqual(creds.user, "disposable_u")
        XCTAssertEqual(creds.password, "disposable_p")

        // 8. Valid 0600 descriptor admits ONCE and constructs composition with isolated store
        let validDesc = try writeDescriptor(name: "desc_valid.json")
        let (ctx, preparedRoot) = try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: validDesc, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        )
        XCTAssertEqual(ctx.attemptId, "h5-single-001")
        XCTAssertEqual(ctx.h3PassMsgId, "MSG:h3-pass-canonical-001")
        XCTAssertEqual(ctx.architectH5ReleaseMsgId, "MSG:arch-h5-release-canonical-001")
        let comp = try H5DisposableNativeTestHostComposition(
            manifest: ctx,
            disposableDataDirectory: preparedRoot,
            disposableRPCUser: creds.user,
            disposableRPCPassword: creds.password,
            customCredentialStore: InMemoryIsolatedAuthStore(),
            customExchangeURLSession: nil,
            customRPCURLSession: nil
        )
        XCTAssertTrue(comp.rpcClient.isBroadcastRestricted)

        // 9. Replay of the SAME attempt_id (even with a fresh empty root) MUST fail closed atomically!
        let freshRoot2 = tmpDir.appendingPathComponent("fresh_root_2")
        let replayDesc = try writeDescriptor(name: "desc_replay.json", disposableRoot: freshRoot2.path)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.admitAndConsumeSingleAttemptInternal(
            descriptorURL: replayDesc, executableURL: fakeExecURL, canonicalRegistryURL: ledgerDir
        )) { err in
            guard case .staleAuthorityRejected = err as? WalletLinkError else {
                return XCTFail("Expected staleAuthorityRejected on replayed attempt_id, got \(err)")
            }
        }

        // 10. INT-04ABW W3: Non-0700 canonical registry directory rejected fail-closed; marker write failure handled & unlinked!
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ledgerDir.path)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.consumeSingleAttemptAtomically(
            attemptId: "h5-single-002",
            ledgerDirectory: ledgerDir
        )) { err in
            guard case .staleAuthorityRejected = err as? WalletLinkError else {
                return XCTFail("Expected staleAuthorityRejected on non-0700 registry directory, got \(err)")
            }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ledgerDir.path)
        XCTAssertThrowsError(try H5LaunchAdmissionGate.consumeSingleAttemptAtomicallyInternal(
            attemptId: "h5-write-fail-003",
            ledgerDirectory: ledgerDir,
            writeBytes: { _, _, _ in errno = EIO; return -1 }
        ))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: ledgerDir.appendingPathComponent("h5-write-fail-003.consumed").path),
            "Failed marker write must unlink incomplete marker cleanly"
        )
    }

    // MARK: - INT-04ACW W1: Pure Signing Identity, Embedded Profile & Exact Keychain Group Set Validation (Zero Real Keychain Access)

    func testH5IsolatedKeychainCapabilityValidatesExactSigningIdentityProfileAndGroupSet() throws {
        let exactGroup = H5IsolatedKeychainCapability.nonProductionAccessGroup
        let validMeta = H5SigningIdentityMetadata(
            isSignatureValid: true,
            isEmbeddedProfilePresent: true,
            teamIdentifier: "S8QMQZA656",
            applicationIdentifier: "S8QMQZA656.pool.sentineldefensetechnologies.h3disposable",
            keychainAccessGroups: [exactGroup]
        )

        // 1. Exact valid dedicated non-production metadata passes and returns scoped KeychainHelper
        let helper = try H5IsolatedKeychainCapability.validateSigningIdentity(validMeta)
        XCTAssertEqual(helper.serviceName, H5IsolatedKeychainCapability.nonProductionServiceName)
        XCTAssertEqual(helper.accessGroup, exactGroup)

        // 2. Negative cases: invalid signature, missing embedded profile, wrong/missing team, missing/unexpected/production app ID,
        //    empty/extra/wildcard/production keychain-access-groups MUST ALL fail closed!
        let rejectedCases: [(String, H5SigningIdentityMetadata)] = [
            ("invalid_signature", H5SigningIdentityMetadata(isSignatureValid: false, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: exactGroup, keychainAccessGroups: [exactGroup])),
            ("missing_profile", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: false, teamIdentifier: "S8QMQZA656", applicationIdentifier: exactGroup, keychainAccessGroups: [exactGroup])),
            ("missing_team", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: nil, applicationIdentifier: exactGroup, keychainAccessGroups: [exactGroup])),
            ("wrong_team", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "WRONGTEAM1", applicationIdentifier: exactGroup, keychainAccessGroups: [exactGroup])),
            ("missing_app_id", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: nil, keychainAccessGroups: [exactGroup])),
            ("unexpected_app_id", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: "S8QMQZA656.pool.sentineldefensetechnologies.other", keychainAccessGroups: [exactGroup])),
            ("production_app_id", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: "S8QMQZA656.pool.sentineldefensetechnologies.co.za", keychainAccessGroups: [exactGroup])),
            ("empty_groups", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: exactGroup, keychainAccessGroups: [])),
            ("extra_group", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: exactGroup, keychainAccessGroups: [exactGroup, "S8QMQZA656.extra.group"])),
            ("wildcard_group", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: exactGroup, keychainAccessGroups: ["S8QMQZA656.*"])),
            ("production_group", H5SigningIdentityMetadata(isSignatureValid: true, isEmbeddedProfilePresent: true, teamIdentifier: "S8QMQZA656", applicationIdentifier: exactGroup, keychainAccessGroups: [exactGroup, "S8QMQZA656.pool.sentineldefensetechnologies.co.za"]))
        ]
        for (label, meta) in rejectedCases {
            XCTAssertThrowsError(try H5IsolatedKeychainCapability.validateSigningIdentity(meta), "Expected '\(label)' to fail closed") { err in
                guard case .insecureTransport = err as? WalletLinkError else {
                    return XCTFail("Expected insecureTransport for '\(label)', got \(err)")
                }
            }
        }
    }
}
