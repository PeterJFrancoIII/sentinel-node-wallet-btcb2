import Foundation
import CLibSecp256k1

/// Private internal secp256k1 compressed public-key curve-point validator (`INT-04QW` H2).
///
/// Wraps upstream `bitcoin-core/secp256k1` `v0.8.0` via the single parse-only C entrypoint
/// `sentinel_secp256k1_validate_compressed_pubkey` (`secp256k1_ec_pubkey_parse` on `secp256k1_context_static`).
/// Exposes zero signing, secret-key import, tweaking, or key-export capability.
internal enum Secp256k1PubkeyValidator {
    /// Returns `true` iff `bytes` is a 33-byte compressed SEC1 pubkey (`0x02`/`0x03` prefix)
    /// that parses to a valid point on the secp256k1 curve.
    internal static func isValidCompressedPubkey(_ bytes: Data) -> Bool {
        guard bytes.count == 33 else { return false }
        return bytes.withUnsafeBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            return sentinel_secp256k1_validate_compressed_pubkey(ptr, bytes.count) == 1
        }
    }

    /// Returns `true` iff `hex` is a 66-character lowercase/valid hex string encoding a 33-byte
    /// compressed SEC1 pubkey that parses to a valid point on the secp256k1 curve.
    internal static func isValidCompressedPubkeyHex(_ hex: String) -> Bool {
        guard hex.count == 66,
              hex.hasPrefix("02") || hex.hasPrefix("03"),
              hex.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else {
            return false
        }
        var data = Data(capacity: 33)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return false }
            data.append(byte)
            idx = next
        }
        return isValidCompressedPubkey(data)
    }
}
