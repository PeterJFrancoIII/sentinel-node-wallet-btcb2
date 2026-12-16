import Foundation
import Security
import CryptoKit
import Darwin
import NodePocketCore

/// Exact displayed challenge-bound operator consent snapshot (`INT-04XW` W1).
public struct DisplayedChallengeConsentSnapshot: Sendable, Equatable {
    public let pairingId: String
    public let requestId: String
    public let nonce: String
    public let walletAddress: String
    public let expectedOrigin: String
    public let canonicalSigningMessage: String
    public let challengeExpiresAtMs: Int64
    public let displayedAtMs: Int64

    public init(
        pairingId: String,
        requestId: String,
        nonce: String,
        walletAddress: String,
        expectedOrigin: String,
        canonicalSigningMessage: String,
        challengeExpiresAtMs: Int64,
        displayedAtMs: Int64
    ) {
        self.pairingId = pairingId
        self.requestId = requestId
        self.nonce = nonce
        self.walletAddress = walletAddress
        self.expectedOrigin = expectedOrigin
        self.canonicalSigningMessage = canonicalSigningMessage
        self.challengeExpiresAtMs = challengeExpiresAtMs
        self.displayedAtMs = displayedAtMs
    }

    public static func fromDisplayedChallenge(
        _ challenge: WalletLinkChallenge,
        serverSigningMessage: String? = nil,
        displayedAtMs: Int64
    ) throws -> DisplayedChallengeConsentSnapshot {
        let exactMsg = try WalletLinkCanonicalJSON.verifyOptionalServerSigningMessage(serverSigningMessage, against: challenge)
        return DisplayedChallengeConsentSnapshot(
            pairingId: challenge.pairingId,
            requestId: challenge.requestId,
            nonce: challenge.nonce,
            walletAddress: challenge.walletAddress,
            expectedOrigin: challenge.origin,
            canonicalSigningMessage: exactMsg,
            challengeExpiresAtMs: challenge.expiresAtMs,
            displayedAtMs: displayedAtMs
        )
    }
}

/// Sanitized, manifest-pinned H5 qualification context (`INT-04YW` W1).
public struct H5SanitizedManifestContext: Sendable, Equatable {
    public static let requiredHTTPSOrigin = "https://localhost:18443"
    public static let requiredManifestId = "int03r-dual-ledger-regtest-manifest-v1"
    public static let requiredKnotsSubversion = "/Satoshi:29.4.3/Knots:20260508/"
    public static let requiredCoreSubversion = "/Satoshi:30.5.0/"
    public static let exchangeReservedPorts: ClosedRange<Int> = 28643...28646

    public let architectH5ReleaseMsgId: String
    public let h3PassMsgId: String
    public let expectedExchangeCommit: String
    public let expectedWalletCommit: String
    public let attemptId: String
    public let trustedHTTPSOrigin: String
    public let pinnedTestCADER: Data
    public let btcb2CheckpointHeight: Int
    public let btcb2ChainInstanceId: String
    public let btcChainInstanceId: String
    public let disposableOperatorUsername: String
    public let disposableWalletName: String
    public let disposableWalletAddress: String
    public let localKnotsRPCHost: String
    public let localKnotsRPCPort: Int
    public let localKnotsP2PPort: Int

    public init(
        architectH5ReleaseMsgId: String = "",
        h3PassMsgId: String = "",
        expectedExchangeCommit: String = "",
        expectedWalletCommit: String = "",
        attemptId: String,
        trustedHTTPSOrigin: String,
        pinnedTestCADER: Data,
        btcb2CheckpointHeight: Int,
        btcb2ChainInstanceId: String,
        btcChainInstanceId: String,
        disposableOperatorUsername: String,
        disposableWalletName: String,
        disposableWalletAddress: String,
        localKnotsRPCHost: String = "127.0.0.1",
        localKnotsRPCPort: Int,
        localKnotsP2PPort: Int = 28744
    ) throws {
        guard !attemptId.isEmpty else {
            throw WalletLinkError.invalidChallengeField("H5 attemptId must be non-empty.")
        }
        guard trustedHTTPSOrigin == Self.requiredHTTPSOrigin else {
            throw WalletLinkError.untrustedOrigin("H5 manifest origin must equal exact '\(Self.requiredHTTPSOrigin)' (got '\(trustedHTTPSOrigin)').")
        }
        guard !pinnedTestCADER.isEmpty else {
            throw WalletLinkError.insecureTransport("H5 manifest must supply explicit pinned test CA DER bytes.")
        }
        guard btcb2CheckpointHeight > 0 else {
            throw WalletLinkError.invalidChallengeField("btcb2CheckpointHeight must be > 0.")
        }
        guard WalletLinkConstants.isValidChainInstanceId(btcb2ChainInstanceId),
              WalletLinkConstants.isValidChainInstanceId(btcChainInstanceId),
              btcb2ChainInstanceId != btcChainInstanceId else {
            throw WalletLinkError.chainInstanceMismatch(expected: "distinct 64-hex non-genesis BTCB2/BTC anchors", actual: "\(btcb2ChainInstanceId) vs \(btcChainInstanceId)")
        }
        guard localKnotsRPCHost == "127.0.0.1" else {
            throw WalletLinkError.insecureTransport("Disposable H5 Knots RPC must remain strictly loopback 127.0.0.1.")
        }
        guard localKnotsRPCPort > 0 && localKnotsRPCPort <= 65535 &&
              localKnotsP2PPort > 0 && localKnotsP2PPort <= 65535 &&
              localKnotsRPCPort != localKnotsP2PPort &&
              localKnotsRPCPort != 18443 && localKnotsP2PPort != 18443 &&
              !Self.exchangeReservedPorts.contains(localKnotsRPCPort) &&
              !Self.exchangeReservedPorts.contains(localKnotsP2PPort) else {
            throw WalletLinkError.invalidChallengeField("Wallet H5 RPC/P2P ports must be distinct, != 18443, and disjoint from Exchange observer ports 28643-28646.")
        }
        self.architectH5ReleaseMsgId = architectH5ReleaseMsgId
        self.h3PassMsgId = h3PassMsgId
        self.expectedExchangeCommit = expectedExchangeCommit
        self.expectedWalletCommit = expectedWalletCommit
        self.attemptId = attemptId
        self.trustedHTTPSOrigin = trustedHTTPSOrigin
        self.pinnedTestCADER = pinnedTestCADER
        self.btcb2CheckpointHeight = btcb2CheckpointHeight
        self.btcb2ChainInstanceId = btcb2ChainInstanceId
        self.btcChainInstanceId = btcChainInstanceId
        self.disposableOperatorUsername = disposableOperatorUsername
        self.disposableWalletName = disposableWalletName
        self.disposableWalletAddress = disposableWalletAddress
        self.localKnotsRPCHost = localKnotsRPCHost
        self.localKnotsRPCPort = localKnotsRPCPort
        self.localKnotsP2PPort = localKnotsP2PPort
    }
}

/// Strict loader for Exchange's sanitized H5 harness manifest (`int03r-dual-ledger-regtest-manifest-v1`)
/// and independently communicated manifest + CA DER SHA-256 digests (`INT-04YW` W1).
public enum H5ExchangeSanitizedManifestLoader {
    public static func loadAndVerify(
        architectH5ReleaseMsgId: String,
        expectedAttemptId: String,
        manifestURL: URL,
        expectedManifestSHA256Hex: String,
        caDERURL: URL,
        expectedCADERSHA256Hex: String,
        disposableOperatorUsername: String,
        disposableWalletName: String,
        disposableWalletAddress: String,
        localKnotsRPCPort: Int
    ) throws -> H5SanitizedManifestContext {
        guard architectH5ReleaseMsgId.hasPrefix("MSG:") && architectH5ReleaseMsgId.count > 8 else {
            throw WalletLinkError.unauthenticated("Recorded Architect H5 release message ID (MSG:...) is required before launch.")
        }
        let rawManifest = try Data(contentsOf: manifestURL)
        let actualManifestSHA = SHA256.hash(data: rawManifest).map { String(format: "%02x", $0) }.joined()
        guard actualManifestSHA == expectedManifestSHA256Hex.lowercased() else {
            throw WalletLinkError.staleAuthorityRejected("H5 manifest SHA-256 mismatch: expected \(expectedManifestSHA256Hex.lowercased()), got \(actualManifestSHA).")
        }
        let rawCADER = try Data(contentsOf: caDERURL)
        let actualCASHA = SHA256.hash(data: rawCADER).map { String(format: "%02x", $0) }.joined()
        guard actualCASHA == expectedCADERSHA256Hex.lowercased() else {
            throw WalletLinkError.insecureTransport("H5 pinned CA DER SHA-256 mismatch: expected \(expectedCADERSHA256Hex.lowercased()), got \(actualCASHA).")
        }
        guard SecCertificateCreateWithData(nil, rawCADER as CFData) != nil else {
            throw WalletLinkError.insecureTransport("H5 pinned CA file is not a valid DER X.509 certificate.")
        }

        let ast = try TradePreviewCanonicalJSON.parseStrict(from: rawManifest)
        guard case .object(let rootMembers) = ast else {
            throw WalletLinkError.malformedSchema("H5 manifest root must be a JSON object.")
        }
        let root = Dictionary(uniqueKeysWithValues: rootMembers.map { ($0.key, $0.value) })

        func reqStr(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> String {
            guard case .string(let s) = dict[key] else { throw WalletLinkError.malformedSchema("Missing string '\(key)' in H5 manifest.") }
            return s
        }
        func reqBool(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> Bool {
            guard case .bool(let b) = dict[key] else { throw WalletLinkError.malformedSchema("Missing bool '\(key)' in H5 manifest.") }
            return b
        }
        func reqInt(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> Int {
            guard case .integer(let n) = dict[key] else { throw WalletLinkError.malformedSchema("Missing integer '\(key)' in H5 manifest.") }
            return Int(n)
        }
        func reqObj(_ dict: [String: TradePreviewCanonicalJSON.Value], _ key: String) throws -> [String: TradePreviewCanonicalJSON.Value] {
            guard case .object(let m) = dict[key] else { throw WalletLinkError.malformedSchema("Missing object '\(key)' in H5 manifest.") }
            return Dictionary(uniqueKeysWithValues: m.map { ($0.key, $0.value) })
        }

        guard try reqStr(root, "manifest_id") == H5SanitizedManifestContext.requiredManifestId,
              try reqStr(root, "attempt_id") == expectedAttemptId,
              try reqStr(root, "scope") == "REGTEST_FIXTURE_ONLY",
              try reqStr(root, "live_fixture_role") == "maker_only_synthetic",
              try reqBool(root, "authoritative") == false,
              try reqBool(root, "proof_profile_ratified") == false,
              try reqBool(root, "trading_enabled") == false,
              try reqBool(root, "distinct_checkpoints_verified") == true else {
            throw WalletLinkError.staleAuthorityRejected("H5 manifest mandatory scope/role/attempt/authority gates failed.")
        }
        let origin = try reqStr(root, "exchange_origin")
        let ledgers = try reqObj(root, "ledgers")
        let btcb2 = try reqObj(ledgers, "BTCB2")
        let btc = try reqObj(ledgers, "BTC")

        guard try reqStr(btcb2, "chain_id") == "BTCB2",
              try reqStr(btcb2, "network") == "regtest",
              try reqInt(btcb2, "checkpoint_height") == 101,
              try reqStr(btcb2, "observer_subversion") == H5SanitizedManifestContext.requiredKnotsSubversion,
              try reqBool(btcb2, "observer_verified_via_rpc") == true,
              try reqStr(btcb2, "p2p_peer") == "127.0.0.1:28644" else {
            throw WalletLinkError.chainMismatch(expected: "BTCB2 regtest height=101 Knots 29.4.3 peer=127.0.0.1:28644", actual: "invalid ledgers.BTCB2")
        }
        guard try reqStr(btc, "chain_id") == "BTC",
              try reqStr(btc, "network") == "regtest",
              try reqInt(btc, "checkpoint_height") == 101,
              try reqStr(btc, "observer_subversion") == H5SanitizedManifestContext.requiredCoreSubversion,
              try reqBool(btc, "distinct_bitcoin_core_binary") == true,
              try reqBool(btc, "observer_verified_via_rpc") == true,
              try reqStr(btc, "p2p_peer") == "127.0.0.1:28646" else {
            throw WalletLinkError.chainMismatch(expected: "BTC regtest height=101 Core 30.5.0 peer=127.0.0.1:28646", actual: "invalid ledgers.BTC")
        }

        let btcb2Height = try reqInt(btcb2, "checkpoint_height")
        let btcb2Hash = try reqStr(btcb2, "chain_instance_id")
        let btcHash = try reqStr(btc, "chain_instance_id")

        return try H5SanitizedManifestContext(
            architectH5ReleaseMsgId: architectH5ReleaseMsgId,
            attemptId: expectedAttemptId,
            trustedHTTPSOrigin: origin,
            pinnedTestCADER: rawCADER,
            btcb2CheckpointHeight: btcb2Height,
            btcb2ChainInstanceId: btcb2Hash,
            btcChainInstanceId: btcHash,
            disposableOperatorUsername: disposableOperatorUsername,
            disposableWalletName: disposableWalletName,
            disposableWalletAddress: disposableWalletAddress,
            localKnotsRPCPort: localKnotsRPCPort
        )
    }
}

/// Protected local release descriptor prepared by the trusted operator/launcher AFTER independently
/// reading back canonical H3 PASS and the Architect's explicit H5 release from Shared Cognitive Memory (`INT-04ZW` W2).
///
/// IMPORTANT TRUST BOUNDARY:
/// This local descriptor does NOT authenticate Shared Cognitive Memory by itself. The trusted local operator/launcher
/// performs the canonical SCM readback, verifies exact Exchange/Wallet commits and executable SHA-256, and passes
/// this `0600` non-symlink descriptor (with ZERO secrets) to the disposable host.
public struct H5LocalReleaseDescriptor: Sendable, Equatable {
    public static let requiredSchemaVersion = "sentinel-h5-local-release-descriptor-v1"

    public let h3PassMsgId: String
    public let architectReleaseMsgId: String
    public let attemptId: String
    public let expectedExchangeCommit: String
    public let expectedWalletCommit: String
    public let expectedExecutableSHA256: String
    public let manifestURL: URL
    public let expectedManifestSHA256: String
    public let caDERURL: URL
    public let expectedCADERSHA256: String
    public let approvedDisposableRoot: URL
    public let expectedBTCB2CheckpointHeight: Int
    public let expectedBTCB2ChainInstanceId: String
    public let expectedBTCChainInstanceId: String
    public let walletRPCPort: Int
    public let walletP2PPort: Int
    public let disposableOperatorUsername: String
    public let disposableWalletName: String
    public let disposableWalletAddress: String
}

/// Launch admission gate enforcing local descriptor integrity, executable SHA-256 binding,
/// canonical fresh owned disposable root (no symlinks / no production data), exact manifest/ledger identity,
/// and atomic single-attempt consumption BEFORE any network operation (`INT-04ZW` W2).
public enum H5LaunchAdmissionGate {
    /// One canonical fixed owner-only durable attempt registry outside disposable temp cleanup
    /// and outside production `~/Library/Application Support/NodePocketBTCB2` (`INT-04AAW` W2).
    /// Callers CANNOT swap this directory via environment variables to reset single-attempt replay protection.
    public static var canonicalAttemptRegistryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".sentinel-h5-attempt-registry", isDirectory: true)
    }

    private static let allowedDescriptorKeys: Set<String> = [
        "schema_version",
        "scm_readback_attested_by_operator",
        "h3_pass_msg_id",
        "architect_release_msg_id",
        "attempt_id",
        "canonical_attempt_registry_path",
        "expected_exchange_commit",
        "expected_wallet_commit",
        "expected_executable_sha256",
        "manifest_path",
        "manifest_sha256",
        "ca_der_path",
        "ca_der_sha256",
        "approved_disposable_root",
        "expected_btcb2_checkpoint_height",
        "expected_btcb2_chain_instance_id",
        "expected_btc_chain_instance_id",
        "wallet_rpc_port",
        "wallet_p2p_port",
        "disposable_operator_username",
        "disposable_wallet_name",
        "disposable_wallet_address"
    ]

    public static func isLowercaseHex(_ s: String, length: Int) -> Bool {
        guard s.count == length else { return false }
        return s.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    public static func verifyRegularOwnedFile(at url: URL, requireMode0600: Bool) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            throw WalletLinkError.staleAuthorityRejected("Required file does not exist or cannot be stat'd: \(url.lastPathComponent)")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw WalletLinkError.staleAuthorityRejected("Symlinks and non-regular files are rejected for H5 launch admission: \(url.lastPathComponent)")
        }
        guard st.st_uid == getuid() else {
            throw WalletLinkError.staleAuthorityRejected("File must be owned by current local operator UID: \(url.lastPathComponent)")
        }
        if requireMode0600 {
            let perms = st.st_mode & 0o777
            guard perms == 0o600 else {
                throw WalletLinkError.staleAuthorityRejected("Protected file must have strict 0600 permissions (got \(String(perms, radix: 8))): \(url.lastPathComponent)")
            }
        }
    }

    /// Ensures `rootURL` is a fresh, non-symlink, non-production directory under an approved disposable temp prefix.
    public static func verifyAndPrepareFreshDisposableRoot(
        _ rootURL: URL,
        allowedTempBasePrefixes: [String]? = nil
    ) throws -> URL {
        let rawPath = rootURL.path
        guard rawPath.hasPrefix("/"), !rawPath.contains("..") else {
            throw WalletLinkError.staleAuthorityRejected("Disposable root must be an absolute normalized path without traversal.")
        }
        let lowered = rawPath.lowercased()
        guard !lowered.contains("application support"), !lowered.contains("nodepocketbtcb2") else {
            throw WalletLinkError.staleAuthorityRejected("Disposable root must NEVER touch production Application Support or NodePocketBTCB2 paths.")
        }

        // Check no component is a symlink for existing ancestors
        let fm = FileManager.default
        var probe = rootURL
        while probe.path != "/" {
            var st = stat()
            if lstat(probe.path, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFLNK {
                    throw WalletLinkError.staleAuthorityRejected("Symlink component rejected in disposable root path.")
                }
                break
            }
            probe = probe.deletingLastPathComponent()
        }

        let canonicalTempDir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        let prefixes = allowedTempBasePrefixes ?? ["/private/tmp/sentinel-h5-disposable/", canonicalTempDir.hasSuffix("/") ? canonicalTempDir : canonicalTempDir + "/"]
        let parentResolved = rootURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        let candidateCanonical = (parentResolved.hasSuffix("/") ? parentResolved : parentResolved + "/") + rootURL.lastPathComponent
        guard prefixes.contains(where: { candidateCanonical.hasPrefix($0) }) else {
            throw WalletLinkError.staleAuthorityRejected("Disposable root must reside strictly under an approved isolated disposable temp prefix.")
        }

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: candidateCanonical, isDirectory: &isDir) {
            var st = stat()
            guard lstat(candidateCanonical, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else {
                throw WalletLinkError.staleAuthorityRejected("Existing disposable root must be an owned non-symlink directory.")
            }
            let existing = try fm.contentsOfDirectory(atPath: candidateCanonical)
            guard existing.isEmpty else {
                throw WalletLinkError.staleAuthorityRejected("Disposable root must be a fresh empty directory; refusing to reuse non-empty path.")
            }
        } else {
            try fm.createDirectory(atPath: candidateCanonical, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        return URL(fileURLWithPath: candidateCanonical, isDirectory: true)
    }

    /// Atomically consumes a single-use `attemptId` using POSIX `O_CREAT | O_EXCL` BEFORE any network operation.
    /// Enforces strict owner-only `0700` directory mode and durably verifies full write/fsync/close (`INT-04ABW` W3).
    public static func consumeSingleAttemptAtomically(attemptId: String, ledgerDirectory: URL) throws {
        try consumeSingleAttemptAtomicallyInternal(attemptId: attemptId, ledgerDirectory: ledgerDirectory)
    }

    internal static func consumeSingleAttemptAtomicallyInternal(
        attemptId: String,
        ledgerDirectory: URL,
        writeBytes: (Int32, UnsafeRawPointer?, Int) -> Int = { Darwin.write($0, $1, $2) }
    ) throws {
        guard !attemptId.isEmpty,
              attemptId.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }) else {
            throw WalletLinkError.invalidChallengeField("H5 attempt_id contains invalid characters.")
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: ledgerDirectory.path) {
            try fm.createDirectory(at: ledgerDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        var dirStat = stat()
        guard lstat(ledgerDirectory.path, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == getuid() else {
            throw WalletLinkError.staleAuthorityRejected("Attempt ledger directory must be an owned non-symlink directory.")
        }
        let perms = dirStat.st_mode & 0o777
        guard perms == 0o700 else {
            throw WalletLinkError.staleAuthorityRejected("Canonical attempt registry directory must have strict owner-only 0700 permissions (got \(String(perms, radix: 8))).")
        }
        let markerPath = ledgerDirectory.appendingPathComponent("\(attemptId).consumed").path
        let fd = open(markerPath, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        if fd < 0 {
            if errno == EEXIST {
                throw WalletLinkError.staleAuthorityRejected("Single-use H5 attempt '\(attemptId)' has already been consumed; replay denied fail-closed.")
            }
            throw WalletLinkError.staleAuthorityRejected("Failed to atomically create H5 attempt marker (errno=\(errno)).")
        }

        let payloadData = Data("consumed_attempt=\(attemptId)\n".utf8)
        var totalWritten = 0
        var writeErr: Int32 = 0
        payloadData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while totalWritten < payloadData.count {
                let n = writeBytes(fd, base.advanced(by: totalWritten), payloadData.count - totalWritten)
                if n < 0 {
                    if errno == EINTR { continue }
                    writeErr = errno
                    break
                }
                if n == 0 {
                    writeErr = EIO
                    break
                }
                totalWritten += n
            }
        }
        guard totalWritten == payloadData.count else {
            _ = close(fd)
            _ = unlink(markerPath)
            throw WalletLinkError.staleAuthorityRejected("Failed to durably write H5 attempt marker (errno=\(writeErr), wrote \(totalWritten)/\(payloadData.count)).")
        }
        guard fsync(fd) == 0 else {
            let syncErr = errno
            _ = close(fd)
            _ = unlink(markerPath)
            throw WalletLinkError.staleAuthorityRejected("Failed to fsync H5 attempt marker (errno=\(syncErr)).")
        }
        guard close(fd) == 0 else {
            let closeErr = errno
            _ = unlink(markerPath)
            throw WalletLinkError.staleAuthorityRejected("Failed to close H5 attempt marker cleanly (errno=\(closeErr)).")
        }
    }

    /// Public production admission entry: ALWAYS binds to `H5LaunchAdmissionGate.canonicalAttemptRegistryURL`
    /// (no environment-variable override permitted).
    public static func admitAndConsumeSingleAttempt(
        descriptorURL: URL,
        executableURL: URL
    ) throws -> (context: H5SanitizedManifestContext, disposableRoot: URL) {
        try admitAndConsumeSingleAttemptInternal(
            descriptorURL: descriptorURL,
            executableURL: executableURL,
            canonicalRegistryURL: canonicalAttemptRegistryURL,
            allowedTempBasePrefixes: nil
        )
    }

    /// Internal test-only entry allowing an isolated temp registry in unit tests without mutating `~/.sentinel-h5-attempt-registry`.
    internal static func admitAndConsumeSingleAttemptInternal(
        descriptorURL: URL,
        executableURL: URL,
        canonicalRegistryURL: URL,
        allowedTempBasePrefixes: [String]? = nil
    ) throws -> (context: H5SanitizedManifestContext, disposableRoot: URL) {
        try verifyRegularOwnedFile(at: descriptorURL, requireMode0600: true)
        let rawDesc = try Data(contentsOf: descriptorURL)
        let ast = try TradePreviewCanonicalJSON.parseStrict(from: rawDesc)
        guard case .object(let members) = ast else {
            throw WalletLinkError.malformedSchema("H5 local release descriptor must be a JSON object.")
        }
        let dict = Dictionary(uniqueKeysWithValues: members.map { ($0.key, $0.value) })
        let actualKeys = Set(dict.keys)
        guard actualKeys == allowedDescriptorKeys else {
            throw WalletLinkError.malformedSchema("H5 local release descriptor keys must match exact strict allowlist (zero unknown or secret keys permitted).")
        }

        func reqStr(_ key: String) throws -> String {
            guard case .string(let s) = dict[key], !s.isEmpty else {
                throw WalletLinkError.malformedSchema("Missing or empty string '\(key)' in H5 local release descriptor.")
            }
            return s
        }
        func reqBool(_ key: String) throws -> Bool {
            guard case .bool(let b) = dict[key] else {
                throw WalletLinkError.malformedSchema("Missing bool '\(key)' in H5 local release descriptor.")
            }
            return b
        }
        func reqInt(_ key: String) throws -> Int {
            guard case .integer(let n) = dict[key] else {
                throw WalletLinkError.malformedSchema("Missing integer '\(key)' in H5 local release descriptor.")
            }
            return Int(n)
        }

        guard try reqStr("schema_version") == H5LocalReleaseDescriptor.requiredSchemaVersion else {
            throw WalletLinkError.staleAuthorityRejected("Unsupported H5 local release descriptor schema_version.")
        }
        guard try reqBool("scm_readback_attested_by_operator") == true else {
            throw WalletLinkError.unauthenticated("Trusted operator/launcher must explicitly attest independent canonical SCM readback of H3 PASS and Architect H5 release.")
        }

        let h3PassMsgId = try reqStr("h3_pass_msg_id")
        let archReleaseMsgId = try reqStr("architect_release_msg_id")
        guard h3PassMsgId.hasPrefix("MSG:"), h3PassMsgId.count > 8,
              archReleaseMsgId.hasPrefix("MSG:"), archReleaseMsgId.count > 8,
              h3PassMsgId != archReleaseMsgId else {
            throw WalletLinkError.unauthenticated("Distinct canonical H3 PASS and Architect H5 release MSG IDs are required.")
        }

        let attemptId = try reqStr("attempt_id")
        let descriptorRegistryPath = try reqStr("canonical_attempt_registry_path")
        guard descriptorRegistryPath == canonicalRegistryURL.path else {
            throw WalletLinkError.staleAuthorityRejected(
                "Altered or non-canonical attempt registry path rejected fail-closed (expected '\(canonicalRegistryURL.path)', got '\(descriptorRegistryPath)')."
            )
        }
        let expectedExchangeCommit = try reqStr("expected_exchange_commit").lowercased()
        let expectedWalletCommit = try reqStr("expected_wallet_commit").lowercased()
        let expectedExecSHA = try reqStr("expected_executable_sha256").lowercased()
        guard isLowercaseHex(expectedExchangeCommit, length: 40),
              isLowercaseHex(expectedWalletCommit, length: 40),
              isLowercaseHex(expectedExecSHA, length: 64) else {
            throw WalletLinkError.staleAuthorityRejected("Expected Exchange/Wallet commits (40-hex) and executable SHA-256 (64-hex) must be exact.")
        }

        // Verify actual running executable digest against descriptor's expected_executable_sha256
        try verifyRegularOwnedFile(at: executableURL, requireMode0600: false)
        let execBytes = try Data(contentsOf: executableURL)
        let actualExecSHA = SHA256.hash(data: execBytes).map { String(format: "%02x", $0) }.joined()
        guard actualExecSHA == expectedExecSHA else {
            throw WalletLinkError.staleAuthorityRejected("Executable SHA-256 mismatch: expected \(expectedExecSHA), got \(actualExecSHA).")
        }

        let manifestURL = URL(fileURLWithPath: try reqStr("manifest_path"))
        let caDERURL = URL(fileURLWithPath: try reqStr("ca_der_path"))
        try verifyRegularOwnedFile(at: manifestURL, requireMode0600: false)
        try verifyRegularOwnedFile(at: caDERURL, requireMode0600: false)

        let expectedManifestSHA = try reqStr("manifest_sha256").lowercased()
        let expectedCADERSHA = try reqStr("ca_der_sha256").lowercased()
        let expectedHeight = try reqInt("expected_btcb2_checkpoint_height")
        let expectedBTCB2Id = try reqStr("expected_btcb2_chain_instance_id").lowercased()
        let expectedBTCId = try reqStr("expected_btc_chain_instance_id").lowercased()
        let rpcPort = try reqInt("wallet_rpc_port")
        let p2pPort = try reqInt("wallet_p2p_port")
        let opUser = try reqStr("disposable_operator_username")
        let walletName = try reqStr("disposable_wallet_name")
        let walletAddr = try reqStr("disposable_wallet_address")

        let baseCtx = try H5ExchangeSanitizedManifestLoader.loadAndVerify(
            architectH5ReleaseMsgId: archReleaseMsgId,
            expectedAttemptId: attemptId,
            manifestURL: manifestURL,
            expectedManifestSHA256Hex: expectedManifestSHA,
            caDERURL: caDERURL,
            expectedCADERSHA256Hex: expectedCADERSHA,
            disposableOperatorUsername: opUser,
            disposableWalletName: walletName,
            disposableWalletAddress: walletAddr,
            localKnotsRPCPort: rpcPort
        )
        guard baseCtx.btcb2CheckpointHeight == expectedHeight,
              baseCtx.btcb2ChainInstanceId == expectedBTCB2Id,
              baseCtx.btcChainInstanceId == expectedBTCId else {
            throw WalletLinkError.chainInstanceMismatch(
                expected: "height=\(expectedHeight) btcb2=\(expectedBTCB2Id) btc=\(expectedBTCId)",
                actual: "height=\(baseCtx.btcb2CheckpointHeight) btcb2=\(baseCtx.btcb2ChainInstanceId) btc=\(baseCtx.btcChainInstanceId)"
            )
        }

        let boundContext = try H5SanitizedManifestContext(
            architectH5ReleaseMsgId: archReleaseMsgId,
            h3PassMsgId: h3PassMsgId,
            expectedExchangeCommit: expectedExchangeCommit,
            expectedWalletCommit: expectedWalletCommit,
            attemptId: attemptId,
            trustedHTTPSOrigin: baseCtx.trustedHTTPSOrigin,
            pinnedTestCADER: baseCtx.pinnedTestCADER,
            btcb2CheckpointHeight: baseCtx.btcb2CheckpointHeight,
            btcb2ChainInstanceId: baseCtx.btcb2ChainInstanceId,
            btcChainInstanceId: baseCtx.btcChainInstanceId,
            disposableOperatorUsername: opUser,
            disposableWalletName: walletName,
            disposableWalletAddress: walletAddr,
            localKnotsRPCPort: rpcPort,
            localKnotsP2PPort: p2pPort
        )

        let freshRoot = try verifyAndPrepareFreshDisposableRoot(
            URL(fileURLWithPath: try reqStr("approved_disposable_root")),
            allowedTempBasePrefixes: allowedTempBasePrefixes
        )

        // Atomically consume the single attempt in the canonical fixed registry BEFORE any network operation can occur.
        try consumeSingleAttemptAtomically(attemptId: attemptId, ledgerDirectory: canonicalRegistryURL)

        return (boundContext, freshRoot)
    }
}

/// Protected local RPC credential file loader (`0600` regular non-symlink file, `user:pass` format such as Knots `.cookie`).
/// Avoids passing RPC credentials in process environment variables and never logs secrets.
public enum H5RPCCredentialLoader {
    public static func loadFromProtectedFile(at url: URL) throws -> (user: String, password: String) {
        try H5LaunchAdmissionGate.verifyRegularOwnedFile(at: url, requireMode0600: true)
        let raw = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sep = raw.firstIndex(of: ":") else {
            throw WalletLinkError.unauthenticated("Protected RPC credential file must use 'user:password' format.")
        }
        let user = String(raw[..<sep])
        let pass = String(raw[raw.index(after: sep)...])
        guard !user.isEmpty, !pass.isEmpty else {
            throw WalletLinkError.unauthenticated("Protected RPC credential file contains empty user or password.")
        }
        return (user, pass)
    }
}

/// Pure signing/entitlement metadata validated by `H5IsolatedKeychainCapability` (`INT-04ACW` W1).
public struct H5SigningIdentityMetadata: Sendable, Equatable {
    public let isSignatureValid: Bool
    public let isEmbeddedProfilePresent: Bool
    public let teamIdentifier: String?
    public let applicationIdentifier: String?
    public let keychainAccessGroups: [String]

    public init(
        isSignatureValid: Bool,
        isEmbeddedProfilePresent: Bool,
        teamIdentifier: String?,
        applicationIdentifier: String?,
        keychainAccessGroups: [String]
    ) {
        self.isSignatureValid = isSignatureValid
        self.isEmbeddedProfilePresent = isEmbeddedProfilePresent
        self.teamIdentifier = teamIdentifier
        self.applicationIdentifier = applicationIdentifier
        self.keychainAccessGroups = keychainAccessGroups
    }
}

/// Verifies the exact signed non-production H5 identity, embedded provisioning profile, and
/// dedicated Keychain Access Group set (`INT-04ACW` W1), rejecting missing/unexpected identity,
/// production or wildcard groups, extra groups, or invalid signatures before any Keychain access.
public enum H5IsolatedKeychainCapability {
    public static let expectedTeamIdentifier = "S8QMQZA656"
    public static let expectedBundleIdentifier = "pool.sentineldefensetechnologies.h3disposable"
    public static let expectedApplicationIdentifier = "S8QMQZA656.pool.sentineldefensetechnologies.h3disposable"
    public static let nonProductionServiceName = "pool.sentineldefensetechnologies.h3disposable.auth"
    public static let nonProductionAccessGroup = "S8QMQZA656.pool.sentineldefensetechnologies.h3disposable"
    public static let approvedKeychainAccessGroups: Set<String> = [nonProductionAccessGroup]
    public static let productionAppIdentifiers: Set<String> = [
        "app.nodepocket.btcb2",
        "pool.sentineldefensetechnologies.co.za",
        "S8QMQZA656.pool.sentineldefensetechnologies.co.za"
    ]

    /// Pure deterministic signing-identity and entitlement validator (no Keychain access).
    public static func validateSigningIdentity(_ metadata: H5SigningIdentityMetadata) throws -> KeychainHelper {
        guard metadata.isSignatureValid else {
            throw WalletLinkError.insecureTransport("Code signature validation failed; refusing H5 isolated Keychain access.")
        }
        guard metadata.isEmbeddedProfilePresent else {
            throw WalletLinkError.insecureTransport("Missing Contents/embedded.provisionprofile in H5 disposable app bundle; failing closed.")
        }
        guard let team = metadata.teamIdentifier, team == expectedTeamIdentifier else {
            throw WalletLinkError.insecureTransport("Missing or unexpected signing Team ID (expected '\(expectedTeamIdentifier)', got '\(metadata.teamIdentifier ?? "nil")').")
        }
        guard let appId = metadata.applicationIdentifier, !appId.isEmpty else {
            throw WalletLinkError.insecureTransport("Missing required com.apple.application-identifier entitlement; failing closed.")
        }
        if productionAppIdentifiers.contains(where: { appId.hasSuffix($0) || appId == $0 }) {
            throw WalletLinkError.insecureTransport("H5 disposable host refuses to run under production application-identifier '\(appId)'.")
        }
        guard appId == expectedApplicationIdentifier else {
            throw WalletLinkError.insecureTransport("Unexpected application-identifier '\(appId)' (expected exact '\(expectedApplicationIdentifier)').")
        }
        guard !metadata.keychainAccessGroups.isEmpty else {
            throw WalletLinkError.insecureTransport("Missing required keychain-access-groups entitlement; failing closed.")
        }
        for group in metadata.keychainAccessGroups {
            if group.contains("*") {
                throw WalletLinkError.insecureTransport("Wildcard keychain-access-group '\(group)' rejected fail-closed.")
            }
            if productionAppIdentifiers.contains(where: { group.hasSuffix($0) || group == $0 }) {
                throw WalletLinkError.insecureTransport("Production keychain-access-group '\(group)' rejected fail-closed.")
            }
        }
        let actualGroupSet = Set(metadata.keychainAccessGroups)
        guard actualGroupSet == approvedKeychainAccessGroups && metadata.keychainAccessGroups.count == approvedKeychainAccessGroups.count else {
            throw WalletLinkError.insecureTransport(
                "keychain-access-groups must match exact approved non-production set \(approvedKeychainAccessGroups.sorted()) (got \(metadata.keychainAccessGroups))."
            )
        }
        return KeychainHelper(serviceName: nonProductionServiceName, accessGroup: nonProductionAccessGroup)
    }

    public static func verifyDedicatedNonProductionCapability() throws -> KeychainHelper {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let selfCode = code else {
            throw WalletLinkError.insecureTransport("Unable to inspect current code-signing entitlements for H5 isolated Keychain capability.")
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let sc = staticCode else {
            throw WalletLinkError.insecureTransport("Unable to inspect static code signature for H5 isolated Keychain capability.")
        }
        let signatureValid = (SecStaticCodeCheckValidity(sc, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess)
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sc, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else {
            throw WalletLinkError.insecureTransport("Dedicated non-production signed entitlements unavailable; failing closed before Keychain access.")
        }
        let profileURL = Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        var profileStat = stat()
        let profilePresent = (lstat(profileURL.path, &profileStat) == 0 && (profileStat.st_mode & S_IFMT) == S_IFREG)

        let teamId = info[kSecCodeInfoTeamIdentifier as String] as? String
        let appId = (entitlements["com.apple.application-identifier"] as? String)
            ?? (entitlements["application-identifier"] as? String)
        let groups = entitlements["keychain-access-groups"] as? [String] ?? []

        let metadata = H5SigningIdentityMetadata(
            isSignatureValid: signatureValid,
            isEmbeddedProfilePresent: profilePresent,
            teamIdentifier: teamId,
            applicationIdentifier: appId,
            keychainAccessGroups: groups
        )
        return try validateSigningIdentity(metadata)
    }
}

/// Minimal separate disposable H5 native test-host composition (`INT-04ABW` W2).
/// Public initializer NEVER accepts arbitrary custom `URLSession`s or fallback Keychain helpers,
/// ALWAYS validates DER X.509 CA certificate, and ALWAYS verifies dedicated non-production Keychain entitlement.
public final class H5DisposableNativeTestHostComposition: @unchecked Sendable {
    public let manifest: H5SanitizedManifestContext
    public let authCoordinator: WalletAuthCoordinator
    public let sessionProvider: CoreWalletAuthSessionProvider
    public let pairingStore: WalletLinkPairingStore
    public let rpcClient: BitcoinRPCClient
    public let exchangeClient: WalletLinkClient
    public let proofService: WalletOwnershipProofService
    public let hostCoordinator: SentinelExchangeOptInHostCoordinator

    /// Production H5 disposable composition initializer: verifies dedicated non-production Keychain access group,
    /// validates DER X.509 CA certificate, and forbids arbitrary custom `URLSession` injection.
    public convenience init(
        manifest: H5SanitizedManifestContext,
        disposableDataDirectory: URL,
        disposableRPCUser: String,
        disposableRPCPassword: String
    ) throws {
        let isolatedKeychain = try H5IsolatedKeychainCapability.verifyDedicatedNonProductionCapability()
        try self.init(
            manifest: manifest,
            disposableDataDirectory: disposableDataDirectory,
            disposableRPCUser: disposableRPCUser,
            disposableRPCPassword: disposableRPCPassword,
            customCredentialStore: isolatedKeychain,
            customExchangeURLSession: nil,
            customRPCURLSession: nil
        )
    }

    /// Internal test-only initializer for deterministic mock backend/transport verification (`@testable import`).
    internal init(
        manifest: H5SanitizedManifestContext,
        disposableDataDirectory: URL,
        disposableRPCUser: String,
        disposableRPCPassword: String,
        customCredentialStore: any AuthCredentialStore,
        customExchangeURLSession: URLSession?,
        customRPCURLSession: URLSession?
    ) throws {
        guard let anchorCert = SecCertificateCreateWithData(nil, manifest.pinnedTestCADER as CFData) else {
            throw WalletLinkError.insecureTransport("H5 manifest pinnedTestCADER is not a valid DER X.509 certificate.")
        }
        self.manifest = manifest
        self.authCoordinator = WalletAuthCoordinator(
            dataDirectory: disposableDataDirectory.appendingPathComponent("auth"),
            credentialStore: customCredentialStore
        )
        self.sessionProvider = CoreWalletAuthSessionProvider(coordinator: authCoordinator)
        self.pairingStore = try WalletLinkPairingStore(
            storageDirectory: disposableDataDirectory.appendingPathComponent("wallet_link_store")
        )
        self.rpcClient = BitcoinRPCClient(
            host: manifest.localKnotsRPCHost,
            port: manifest.localKnotsRPCPort,
            user: disposableRPCUser,
            password: disposableRPCPassword,
            urlSession: customRPCURLSession,
            isBroadcastRestricted: true
        )
        self.exchangeClient = try WalletLinkClient(
            trustedOrigins: [manifest.trustedHTTPSOrigin],
            trustedAnchorCertificates: [anchorCert],
            urlSession: customExchangeURLSession
        )
        let checkpoint = try WalletLinkChainCheckpoint(
            checkpointHeight: manifest.btcb2CheckpointHeight,
            chainInstanceId: manifest.btcb2ChainInstanceId
        )
        self.proofService = WalletOwnershipProofService(
            rpcClient: rpcClient,
            checkpoint: checkpoint,
            sessionProvider: sessionProvider
        )
        self.hostCoordinator = SentinelExchangeOptInHostCoordinator(
            trustedOrigin: manifest.trustedHTTPSOrigin,
            ownerUsername: manifest.disposableOperatorUsername,
            walletName: manifest.disposableWalletName,
            selectedAddress: manifest.disposableWalletAddress,
            checkpointHeight: manifest.btcb2CheckpointHeight,
            btcb2ChainInstanceId: manifest.btcb2ChainInstanceId,
            client: exchangeClient,
            pairingStore: pairingStore,
            proofService: proofService,
            sessionProvider: sessionProvider
        )
    }
}
