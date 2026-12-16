import Foundation
import Security

/// Helpers for loading explicit local test CA certificates (PEM/DER) for loopback HTTPS test proxies
/// without ever disabling TLS certificate or hostname validation.
public enum WalletLinkTLS {
    public static func loadCertificate(fromDER derData: Data) throws -> SecCertificate {
        guard let cert = SecCertificateCreateWithData(nil, derData as CFData) else {
            throw WalletLinkError.insecureTransport("Invalid DER X.509 certificate data")
        }
        return cert
    }

    public static func loadCertificates(fromPEM pem: String) throws -> [SecCertificate] {
        let beginMarker = "-----BEGIN CERTIFICATE-----"
        let endMarker = "-----END CERTIFICATE-----"
        var certs: [SecCertificate] = []
        var searchRange = pem.startIndex..<pem.endIndex
        while let begin = pem.range(of: beginMarker, range: searchRange),
              let end = pem.range(of: endMarker, range: begin.upperBound..<pem.endIndex) {
            let b64 = pem[begin.upperBound..<end.lowerBound]
                .components(separatedBy: .whitespacesAndNewlines)
                .joined()
            guard let der = Data(base64Encoded: b64) else {
                throw WalletLinkError.insecureTransport("Malformed base64 inside PEM certificate block")
            }
            certs.append(try loadCertificate(fromDER: der))
            searchRange = end.upperBound..<pem.endIndex
        }
        guard !certs.isEmpty else {
            throw WalletLinkError.insecureTransport("No PEM certificate blocks found")
        }
        return certs
    }
}

/// Delegate enforcing strict fail-closed rejection of all HTTP redirects and proper TLS certificate
/// + hostname validation (with optional explicit test CA anchors for loopback HTTPS test proxies).
private final class WalletLinkSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let trustedAnchorCertificates: [SecCertificate]

    init(trustedAnchorCertificates: [SecCertificate] = []) {
        self.trustedAnchorCertificates = trustedAnchorCertificates
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        // If no explicit test CA anchors are configured, use normal system TLS validation.
        guard !trustedAnchorCertificates.isEmpty else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        // Explicit test CA trust ONLY, with strict SSL hostname validation enabled.
        let host = challenge.protectionSpace.host as CFString
        let sslPolicy = SecPolicyCreateSSL(true, host)
        SecTrustSetPolicies(serverTrust, sslPolicy)
        SecTrustSetAnchorCertificates(serverTrust, trustedAnchorCertificates as CFArray)
        SecTrustSetAnchorCertificatesOnly(serverTrust, true)

        var cfError: CFError?
        if SecTrustEvaluateWithError(serverTrust, &cfError) {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

/// Minimal outbound HTTPS client implementing `sentinel-wallet-link/v1`
/// (`POST /api/v1/wallet-link/{start,status,proof,revoke}`).
/// Enforces trusted configured origin allowlist, normal TLS or explicit test-CA TLS validation with
/// hostname checking, strict no-redirect, narrow `Authorization: Bearer <device_credential>` header
/// (no cookies/session), and bounded TTLs.
public final class WalletLinkClient: @unchecked Sendable {
    public let trustedOrigins: Set<String>
    public let allowLoopbackHTTPForTesting: Bool
    private let session: URLSession
    private let delegate: WalletLinkSessionDelegate

    public init(
        trustedOrigins: Set<String>,
        allowLoopbackHTTPForTesting: Bool = false,
        trustedAnchorCertificates: [SecCertificate] = [],
        timeoutInterval: TimeInterval = 10.0,
        urlSession: URLSession? = nil
    ) throws {
        var normalized = Set<String>()
        for origin in trustedOrigins {
            normalized.insert(try Self.normalizeAndValidateOrigin(origin, allowLoopbackHTTP: allowLoopbackHTTPForTesting))
        }
        self.trustedOrigins = normalized
        self.allowLoopbackHTTPForTesting = allowLoopbackHTTPForTesting
        self.delegate = WalletLinkSessionDelegate(trustedAnchorCertificates: trustedAnchorCertificates)

        if let provided = urlSession {
            self.session = provided
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeoutInterval
            config.timeoutIntervalForResource = timeoutInterval
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        }
    }

    public static func normalizeAndValidateOrigin(_ raw: String, allowLoopbackHTTP: Bool = false) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            throw WalletLinkError.untrustedOrigin(raw)
        }
        guard components.user == nil && components.password == nil && components.query == nil && components.fragment == nil else {
            throw WalletLinkError.untrustedOrigin(raw)
        }
        guard components.path.isEmpty || components.path == "/" else {
            throw WalletLinkError.untrustedOrigin(raw)
        }
        let isLoopback = (host == "127.0.0.1" || host == "localhost")
        if scheme == "https" {
            // Allowed with normal system TLS validation
        } else if scheme == "http" && allowLoopbackHTTP && isLoopback {
            // Explicitly permitted ONLY for isolated loopback regtest fixtures
        } else {
            throw WalletLinkError.insecureTransport("Only HTTPS origins are permitted (got \(scheme)://\(host))")
        }
        if let port = components.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    private func buildEndpointURL(origin: String, path: String) throws -> (normalizedOrigin: String, url: URL) {
        let norm = try Self.normalizeAndValidateOrigin(origin, allowLoopbackHTTP: allowLoopbackHTTPForTesting)
        guard trustedOrigins.contains(norm) else {
            throw WalletLinkError.untrustedOrigin(norm)
        }
        guard let url = URL(string: norm + path) else {
            throw WalletLinkError.untrustedOrigin(norm)
        }
        return (norm, url)
    }

    public func startPairing(
        origin: String,
        request: WalletLinkStartRequest,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) async throws -> WalletLinkStartResponse {
        guard request.protocolId == WalletLinkConstants.protocolId else {
            throw WalletLinkError.invalidChallengeField("Start request protocol must equal \(WalletLinkConstants.protocolId)")
        }
        guard WalletLinkConstants.isValidChainInstanceId(request.chainInstanceId) else {
            throw WalletLinkError.chainInstanceMismatch(
                expected: "64-lowercase-hex non-genesis checkpoint block hash",
                actual: request.chainInstanceId
            )
        }
        let (normOrigin, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/start")
        let data = try await postJSON(url: url, body: request, deviceCredential: nil)
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw WalletLinkError.malformedSchema("Start response is not valid UTF-8")
        }
        _ = try WalletLinkCanonicalJSON.scanTopLevelObjectKeysRejectingDuplicates(rawText)

        let response: WalletLinkStartResponse
        do {
            response = try JSONDecoder().decode(WalletLinkStartResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid start response: \(error.localizedDescription)")
        }
        guard response.protocolId == WalletLinkConstants.protocolId else {
            throw WalletLinkError.malformedSchema("Start response protocol mismatch: \(response.protocolId)")
        }
        guard response.chainId == request.chainId else {
            throw WalletLinkError.chainMismatch(expected: request.chainId, actual: response.chainId)
        }
        guard response.network == request.network else {
            throw WalletLinkError.networkMismatch(expected: request.network, actual: response.network)
        }
        guard response.chainInstanceId == request.chainInstanceId else {
            throw WalletLinkError.chainInstanceMismatch(expected: request.chainInstanceId, actual: response.chainInstanceId)
        }
        guard response.status == .pending else {
            throw WalletLinkError.staleAuthorityRejected("Start response status must be 'pending', got '\(response.status.rawValue)'")
        }
        guard !response.pairingId.isEmpty,
              !response.deviceCredential.isEmpty,
              !response.verificationCode.isEmpty else {
            throw WalletLinkError.malformedSchema("Missing required fields in start response")
        }
        let respOrigin = try Self.normalizeAndValidateOrigin(response.verificationOrigin, allowLoopbackHTTP: allowLoopbackHTTPForTesting)
        guard respOrigin == normOrigin else {
            throw WalletLinkError.untrustedOrigin(response.verificationOrigin)
        }
        let ttl = response.expiresAtMs - nowMs
        guard ttl > 0 else {
            throw WalletLinkError.challengeExpired
        }
        guard ttl <= WalletLinkConstants.maxPendingTTLMs else {
            throw WalletLinkError.pendingTTLExceeded(ttl)
        }
        return response
    }

    public func pollStatus(
        origin: String,
        pairingId: String,
        deviceCredential: String,
        allowRatifiedGate: Bool = false
    ) async throws -> WalletLinkStatusResponse {
        let (_, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/status")
        let data = try await postJSON(
            url: url,
            body: WalletLinkStatusRequest(protocolId: WalletLinkConstants.protocolId, pairingId: pairingId),
            deviceCredential: deviceCredential
        )

        // Validate ORIGINAL raw UTF-8 response bytes for duplicate keys at ALL nesting levels BEFORE decoding.
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw WalletLinkError.malformedSchema("Status response is not valid UTF-8")
        }
        if let rawChallengeSlice = try WalletLinkCanonicalJSON.extractRawNestedObjectSlice(from: rawText, key: "challenge") {
            _ = try WalletLinkCanonicalJSON.decodeStrictChallenge(from: Data(rawChallengeSlice.utf8))
        }

        let response: WalletLinkStatusResponse
        do {
            response = try JSONDecoder().decode(WalletLinkStatusResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid status response: \(error.localizedDescription)")
        }
        guard response.protocolId == WalletLinkConstants.protocolId else {
            throw WalletLinkError.malformedSchema("Status response protocol mismatch: \(response.protocolId)")
        }
        guard response.pairingId == pairingId else {
            throw WalletLinkError.malformedSchema("Status response pairing_id mismatch")
        }
        // Fail closed on inconsistent authority or premature gate promotion.
        if !allowRatifiedGate {
            if response.tradingEnabled || response.proofProfileRatified || response.status == .verified {
                throw WalletLinkError.staleAuthorityRejected(
                    "Unratified prototype cannot report trading_enabled=true, proof_profile_ratified=true, or status=verified."
                )
            }
        }
        if (response.status == .revoked || response.status == .expired || response.status == .denied),
           (response.tradingEnabled || response.challenge != nil) {
            throw WalletLinkError.staleAuthorityRejected(
                "Terminal pairing status '\(response.status.rawValue)' cannot carry active trading authority or challenge."
            )
        }
        // Never accept an opaque signing_message without a typed challenge, and verify byte-for-byte if present.
        if let challenge = response.challenge {
            _ = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(response.signingMessage, against: challenge)
        } else if response.signingMessage != nil {
            throw WalletLinkError.malformedSchema("Server supplied signing_message without typed challenge")
        }
        return response
    }

    public func submitProof(
        origin: String,
        request: WalletLinkProofRequest,
        deviceCredential: String,
        allowRatifiedGate: Bool = false
    ) async throws -> WalletLinkProofResponse {
        guard request.protocolId == WalletLinkConstants.protocolId else {
            throw WalletLinkError.invalidChallengeField("Proof request protocol must equal \(WalletLinkConstants.protocolId)")
        }
        guard request.sigScheme == WalletLinkConstants.sigSchemeBIP322SimpleP2WPKH else {
            throw WalletLinkError.proofUnsupported("Unsupported sig_scheme: \(request.sigScheme)")
        }
        _ = try WalletLinkCanonicalJSON.validateBIP322SimpleP2WPKHWitnessBase64(request.proofB64)

        let (_, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/proof")
        let data = try await postJSON(url: url, body: request, deviceCredential: deviceCredential)
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw WalletLinkError.malformedSchema("Proof response is not valid UTF-8")
        }
        _ = try WalletLinkCanonicalJSON.scanTopLevelObjectKeysRejectingDuplicates(rawText)

        let response: WalletLinkProofResponse
        do {
            response = try JSONDecoder().decode(WalletLinkProofResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid proof response: \(error.localizedDescription)")
        }
        guard response.pairingId == request.pairingId && response.requestId == request.requestId else {
            throw WalletLinkError.malformedSchema("Proof response pairing_id/request_id mismatch")
        }
        guard response.address == request.address && response.sigScheme == request.sigScheme && response.proofB64 == request.proofB64 else {
            throw WalletLinkError.malformedSchema("Proof response address/sig_scheme/proof_b64 mismatch")
        }
        guard !response.gateStatus.isEmpty else {
            throw WalletLinkError.malformedSchema("Proof response missing gate_status")
        }
        if !allowRatifiedGate {
            if response.verified || response.tradingEnabled || response.status == .verified {
                throw WalletLinkError.staleAuthorityRejected(
                    "Unratified prototype cannot report verified=true, trading_enabled=true, or status=verified."
                )
            }
            guard response.gateStatus == "UNVERIFIED_NO_TRADING_PROOF_PROFILE_GATE" else {
                throw WalletLinkError.staleAuthorityRejected(
                    "Unexpected gate_status while proof profile gate is closed: \(response.gateStatus)"
                )
            }
        }
        if (response.status == .revoked || response.status == .expired || response.status == .denied),
           (response.verified || response.tradingEnabled) {
            throw WalletLinkError.staleAuthorityRejected("Terminal pairing status '\(response.status.rawValue)' cannot report active/verified authority.")
        }
        return response
    }

    public func revokePairing(
        origin: String,
        pairingId: String,
        reason: String? = nil,
        deviceCredential: String
    ) async throws -> WalletLinkRevokeResponse {
        let (_, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/revoke")
        let data = try await postJSON(
            url: url,
            body: WalletLinkRevokeRequest(protocolId: WalletLinkConstants.protocolId, pairingId: pairingId, reason: reason),
            deviceCredential: deviceCredential
        )
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw WalletLinkError.malformedSchema("Revoke response is not valid UTF-8")
        }
        _ = try WalletLinkCanonicalJSON.scanTopLevelObjectKeysRejectingDuplicates(rawText)

        let response: WalletLinkRevokeResponse
        do {
            response = try JSONDecoder().decode(WalletLinkRevokeResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid revoke response: \(error.localizedDescription)")
        }
        guard response.protocolId == WalletLinkConstants.protocolId else {
            throw WalletLinkError.malformedSchema("Revoke response protocol mismatch: \(response.protocolId)")
        }
        guard response.pairingId == pairingId else {
            throw WalletLinkError.malformedSchema("Revoke response pairing_id mismatch: expected \(pairingId), got \(response.pairingId)")
        }
        guard response.status == .revoked else {
            throw WalletLinkError.staleAuthorityRejected("Revoke response status must be 'revoked', got '\(response.status.rawValue)'")
        }
        return response
    }

    /// Fetches and fully validates a read-only, non-authoritative synthetic regtest trade-preview envelope via
    /// `POST /api/v1/wallet-link/trade-preview` (`INT-03JW` W1) using exact 3-field request
    /// (`protocol`, `pairing_id`, `request_id`) and wallet bearer credential only.
    /// Enforces response `request_id` binding, independent trusted session/manifest/role/context validation,
    /// canonical digest, Candidate B economic policy, `now < expiry`, and scoped full-envelope idempotency
    /// BEFORE constructing any `TradePreviewDisplayModel`.
    public func fetchTradePreview(
        origin: String,
        pairingId: String,
        requestId: String,
        deviceCredential: String,
        expectedAccountRef: String,
        expectedRole: TradePreviewParticipantRole,
        expectedBTCB2ChainInstanceId: String,
        expectedBTCChainInstanceId: String? = nil,
        idempotencyCache: TradePreviewIdempotencyCache,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) async throws -> ValidatedTradePreview {
        let (normOrigin, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/trade-preview")
        let req = WalletLinkTradePreviewRequest(
            protocolId: TradePreviewConstants.protocolId,
            pairingId: pairingId,
            requestId: requestId
        )
        let data = try await postJSON(url: url, body: req, deviceCredential: deviceCredential)
        return try ValidatedTradePreview.decodeAndValidate(
            rawData: data,
            expectedRequestId: requestId,
            expectedOrigin: normOrigin,
            expectedPairingId: pairingId,
            expectedAccountRef: expectedAccountRef,
            expectedRole: expectedRole,
            expectedBTCB2ChainInstanceId: expectedBTCB2ChainInstanceId,
            expectedBTCChainInstanceId: expectedBTCChainInstanceId,
            idempotencyCache: idempotencyCache,
            nowMs: nowMs
        )
    }

    private func postJSON<Body: Encodable>(
        url: URL,
        body: Body,
        deviceCredential: String?
    ) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpShouldHandleCookies = false
        if let cred = deviceCredential {
            req.setValue("Bearer \(cred)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONEncoder().encode(body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw WalletLinkError.networkUnavailable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw WalletLinkError.malformedSchema("Non-HTTP response received")
        }
        if (300...399).contains(http.statusCode) {
            let loc = http.value(forHTTPHeaderField: "Location") ?? "unknown"
            throw WalletLinkError.redirectRejected(loc)
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data.prefix(256), encoding: .utf8) ?? ""
            throw WalletLinkError.httpError(statusCode: http.statusCode, message: text)
        }
        return data
    }
}
