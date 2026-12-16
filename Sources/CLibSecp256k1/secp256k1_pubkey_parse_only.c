#include "include/secp256k1_pubkey_parse_only.h"
#include "vendor/include/secp256k1.h"

__attribute__((visibility("default")))
int sentinel_secp256k1_validate_compressed_pubkey(const uint8_t *pubkey33, size_t len) {
    if (pubkey33 == NULL || len != 33) {
        return 0;
    }
    if (pubkey33[0] != 0x02 && pubkey33[0] != 0x03) {
        return 0;
    }
    secp256k1_pubkey pubkey;
    return secp256k1_ec_pubkey_parse(secp256k1_context_static, &pubkey, pubkey33, 33) == 1 ? 1 : 0;
}
