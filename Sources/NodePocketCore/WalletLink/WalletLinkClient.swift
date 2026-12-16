import Foundation

/// Delegate enforcing strict fail-closed rejection of all HTTP redirects.
private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Minimal outbound HTTPS client implementing `sentinel-wallet-link/v1`
/// (`POST /api/v1/wallet-link/{start,status,proof,revoke}`).
/// Enforces trusted configured origin allowlist, normal TLS validation, strict no-redirect,
/// narrow `Authorization: Bearer <device_credential>` header (no cookies/session), and bounded TTLs.
public final class WalletLinkClient: @unchecked Sendable {
    public let trustedOrigins: Set<String>
    public let allowLoopbackHTTPForTesting: Bool
    private let session: URLSession
    private let delegate = NoRedirectSessionDelegate()

    public init(
        trustedOrigins: Set<String>,
        allowLoopbackHTTPForTesting: Bool = false,
        timeoutInterval: TimeInterval = 10.0,
        urlSession: URLSession? = nil
    ) throws {
        var normalized = Set<String>()
        for origin in trustedOrigins {
            normalized.insert(try Self.normalizeAndValidateOrigin(origin, allowLoopbackHTTP: allowLoopbackHTTPForTesting))
        }
        self.trustedOrigins = normalized
        self.allowLoopbackHTTPForTesting = allowLoopbackHTTPForTesting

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
        let (normOrigin, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/start")
        let data = try await postJSON(url: url, body: request, deviceCredential: nil)
        let response: WalletLinkStartResponse
        do {
            response = try JSONDecoder().decode(WalletLinkStartResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid start response: \(error.localizedDescription)")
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
        deviceCredential: String
    ) async throws -> WalletLinkStatusResponse {
        let (_, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/status")
        let data = try await postJSON(url: url, body: WalletLinkStatusRequest(pairingId: pairingId), deviceCredential: deviceCredential)

        // If a challenge object is present, enforce strict duplicate/unknown key validation on its exact JSON slice.
        if let rootObj = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
           let challengeObj = rootObj["challenge"], !(challengeObj is NSNull) {
            let challengeData = try JSONSerialization.data(withJSONObject: challengeObj, options: [])
            _ = try WalletLinkCanonicalJSON.decodeStrictChallenge(from: challengeData)
        }
        // Also scan the full raw JSON for any duplicate keys anywhere.
        if let rawText = String(data: data, encoding: .utf8) {
            _ = try WalletLinkCanonicalJSON.scanTopLevelObjectKeysRejectingDuplicates(rawText)
        }

        let response: WalletLinkStatusResponse
        do {
            response = try JSONDecoder().decode(WalletLinkStatusResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid status response: \(error.localizedDescription)")
        }
        guard response.pairingId == pairingId else {
            throw WalletLinkError.malformedSchema("Status response pairing_id mismatch")
        }
        return response
    }

    public func submitProof(
        origin: String,
        request: WalletLinkProofRequest,
        deviceCredential: String
    ) async throws -> WalletLinkProofResponse {
        let (_, url) = try buildEndpointURL(origin: origin, path: "/api/v1/wallet-link/proof")
        let data = try await postJSON(url: url, body: request, deviceCredential: deviceCredential)
        let response: WalletLinkProofResponse
        do {
            response = try JSONDecoder().decode(WalletLinkProofResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid proof response: \(error.localizedDescription)")
        }
        guard response.pairingId == request.pairingId && response.requestId == request.requestId else {
            throw WalletLinkError.malformedSchema("Proof response pairing_id/request_id mismatch")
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
            body: WalletLinkRevokeRequest(pairingId: pairingId, reason: reason),
            deviceCredential: deviceCredential
        )
        do {
            return try JSONDecoder().decode(WalletLinkRevokeResponse.self, from: data)
        } catch {
            throw WalletLinkError.malformedSchema("Invalid revoke response: \(error.localizedDescription)")
        }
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
