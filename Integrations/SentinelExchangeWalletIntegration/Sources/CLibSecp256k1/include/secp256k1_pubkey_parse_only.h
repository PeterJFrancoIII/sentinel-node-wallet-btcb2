#ifndef SENTINEL_SECP256K1_PUBKEY_PARSE_ONLY_H
#define SENTINEL_SECP256K1_PUBKEY_PARSE_ONLY_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Validates that `pubkey33` is a 33-byte compressed SEC1 public key (0x02 or 0x03 prefix)
 * representing a valid point on the secp256k1 curve using upstream libsecp256k1's
 * `secp256k1_ec_pubkey_parse(secp256k1_context_static, ...)`.
 *
 * Returns 1 if valid on-curve compressed pubkey, 0 otherwise.
 * No signing, secret-key loading, tweaking, or key-export operations are exposed.
 */
int sentinel_secp256k1_validate_compressed_pubkey(const uint8_t *pubkey33, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* SENTINEL_SECP256K1_PUBKEY_PARSE_ONLY_H */
