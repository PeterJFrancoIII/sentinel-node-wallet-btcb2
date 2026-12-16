import Foundation
import NodePocketCore

/// Extended `getaddressinfo` response fields used strictly by optional Exchange WalletLink ownership proofs.
/// Keeps standalone `NodePocketCore.AddressInfo` untouched.
public struct WalletLinkAddressInfo: Codable, Sendable {
    public let address: String?
    public let ismine: Bool
    public let ischange: Bool?
    public let solvable: Bool?
    public let desc: String?
    public let iswitness: Bool?
    public let witness_version: Int?
    public let scriptPubKey: String?
    public let pubkey: String?

    public init(
        address: String? = nil,
        ismine: Bool = false,
        ischange: Bool? = nil,
        solvable: Bool? = nil,
        desc: String? = nil,
        iswitness: Bool? = nil,
        witness_version: Int? = nil,
        scriptPubKey: String? = nil,
        pubkey: String? = nil
    ) {
        self.address = address
        self.ismine = ismine
        self.ischange = ischange
        self.solvable = solvable
        self.desc = desc
        self.iswitness = iswitness
        self.witness_version = witness_version
        self.scriptPubKey = scriptPubKey
        self.pubkey = pubkey
    }
}

/// Optional Exchange WalletLink RPC adapters layered strictly over `NodePocketCore.BitcoinRPCClient`'s
/// existing public `call(method:params:walletName:)` entrypoint.
public extension BitcoinRPCClient {
    func getWalletLinkAddressInfo(address: String, walletName: String? = nil) async throws -> WalletLinkAddressInfo {
        try await call(method: "getaddressinfo", params: [address], walletName: walletName)
    }

    /// Non-spending BIP-322 / message ownership proof signing wrapper.
    /// Strictly fail-closed against arbitrary-digest or arbitrary-message signing oracles:
    /// only domain-separated `sentinel-wallet-link/v1:address.prove\n` challenges are permitted.
    func signOwnershipProofMessage(address: String, message: String, walletName: String? = nil) async throws -> String {
        guard message.hasPrefix(WalletLinkConstants.domainPrefix) else {
            throw RPCClientError.serializationError(
                "signOwnershipProofMessage rejects messages without the exact sentinel-wallet-link/v1:address.prove domain prefix."
            )
        }
        return try await call(method: "signmessage", params: [address, message], walletName: walletName)
    }

    /// Verifies a BIP-322 / message signature against an address via the local pinned Knots node.
    func verifyMessage(address: String, signature: String, message: String) async throws -> Bool {
        try await call(method: "verifymessage", params: [address, signature, message])
    }
}

/// Self-contained BIP-173 SegWit v0 Bech32 validator for optional Exchange settlement preflight
/// (keeps standalone `NodePocketCore.Bech32` byte-for-byte identical to pre-integration `main`).
public enum WalletLinkBech32: Sendable {
    private static let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
    private static let generator: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]

    private static func polymod(_ values: [UInt8]) -> UInt32 {
        var chk: UInt32 = 1
        for v in values {
            let b = chk >> 25
            chk = ((chk & 0x1ffffff) << 5) ^ UInt32(v)
            for i in 0..<5 where ((b >> i) & 1) != 0 {
                chk ^= generator[i]
            }
        }
        return chk
    }

    private static func hrpExpand(_ hrp: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(hrp.utf8.count * 2 + 1)
        for b in hrp.utf8 { out.append(b >> 5) }
        out.append(0)
        for b in hrp.utf8 { out.append(b & 31) }
        return out
    }

    private static func convertBits5To8(_ data: [UInt8]) -> [UInt8]? {
        var acc = 0
        var bits = 0
        var ret: [UInt8] = []
        for value in data {
            if value >= 32 { return nil }
            acc = (acc << 5) | Int(value)
            bits += 5
            while bits >= 8 {
                bits -= 8
                ret.append(UInt8((acc >> bits) & 0xff))
            }
        }
        if bits >= 5 || ((acc << (8 - bits)) & 0xff) != 0 {
            return nil
        }
        return ret
    }

    /// Validates a native SegWit v0 address (P2WPKH 20B or P2WSH 32B) for an explicit expected HRP
    /// (e.g. `"bcrt"` for regtest or `"bc"` for mainnet) with full BIP-173 polymod checksum,
    /// mixed-case rejection, 5-to-8-bit conversion, witness version 0, and exact program length checks.
    public static func validateSegWitV0Address(_ address: String, expectedHRP: String) -> Bool {
        let clean = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLower = clean == clean.lowercased()
        let isUpper = clean == clean.uppercased()
        guard isLower || isUpper else { return false }

        let lower = clean.lowercased()
        let hrp = expectedHRP.lowercased()
        let prefix = hrp + "1"
        guard lower.hasPrefix(prefix), lower.count >= prefix.count + 8, lower.count <= 90 else {
            return false
        }

        let dataChars = Array(lower.dropFirst(prefix.count))
        guard dataChars.count >= 6 else { return false }

        var data5Bit: [UInt8] = []
        data5Bit.reserveCapacity(dataChars.count)
        for c in dataChars {
            guard let idx = charset.firstIndex(of: c) else { return false }
            data5Bit.append(UInt8(idx))
        }

        guard polymod(hrpExpand(hrp) + data5Bit) == 1 else {
            return false
        }
        let payload5Bit = Array(data5Bit.dropLast(6))
        guard let witnessVersion = payload5Bit.first, witnessVersion == 0 else {
            return false
        }
        guard let program = convertBits5To8(Array(payload5Bit.dropFirst())) else {
            return false
        }
        return program.count == 20 || program.count == 32
    }
}
