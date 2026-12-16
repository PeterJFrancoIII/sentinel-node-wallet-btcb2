#!/usr/bin/env bash
set -euo pipefail

# Isolated disposable BTCB2/regtest harness for sentinel-wallet-link/v1 (INT-02W).
# - Uses pinned Bitcoin Knots v29.4.3.knots20260508 binaries.
# - Separate ephemeral /tmp datadir, non-colliding RPC port, -listen=0 -noconnect.
# - Never touches ~/Library/Application Support/NodePocketBTCB2, port 8332, Keychain, or mainnet.
# - Produces deterministic nonsecret BIP-322 simple P2WPKH ownership proof vectors for INT-02E.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
KNOTS_BIN_DIR="${SENTINEL_KNOTS_BIN_DIR:-${ROOT_DIR}/.cache/bitcoin-29.4.3.knots20260508/bin}"
BITCOIND="${KNOTS_BIN_DIR}/bitcoind"
BITCOIN_CLI="${KNOTS_BIN_DIR}/bitcoin-cli"
RPC_PORT="${SENTINEL_REGTEST_RPC_PORT:-28443}"
EXPECTED_GENESIS="0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"
CHAIN_INSTANCE_ID="btcb2-regtest-genesis-0f9188f13cb7b2c7"

if [ ! -x "${BITCOIND}" ] || [ ! -x "${BITCOIN_CLI}" ]; then
  echo "ERROR: Pinned Knots binaries not found in ${KNOTS_BIN_DIR}. Run scripts/fetch-verify-knots.sh first." >&2
  exit 1
fi

if [ "${RPC_PORT}" = "8332" ]; then
  echo "ERROR: Refusing to bind production mainnet RPC port 8332." >&2
  exit 1
fi

TMP_DATADIR="$(mktemp -d -t sentinel-wallet-link-regtest-XXXXXX)"
cleanup() {
  "${BITCOIN_CLI}" -regtest -datadir="${TMP_DATADIR}" -rpcport="${RPC_PORT}" stop >/dev/null 2>&1 || true
  sleep 1
  rm -rf "${TMP_DATADIR}"
}
trap cleanup EXIT

"${BITCOIND}" -regtest \
  -datadir="${TMP_DATADIR}" \
  -server=1 \
  -rpcbind=127.0.0.1 \
  -rpcport="${RPC_PORT}" \
  -listen=0 \
  -noconnect \
  -fallbackfee=0.0001 \
  -printtoconsole=0 \
  -daemonwait

cli() {
  "${BITCOIN_CLI}" -regtest -datadir="${TMP_DATADIR}" -rpcport="${RPC_PORT}" "$@"
}

# 1. Fail-closed chain & genesis anchor check
CHAIN="$(cli getblockchaininfo | python3 -c 'import json,sys; print(json.load(sys.stdin)["chain"])')"
GENESIS="$(cli getblockhash 0)"
if [ "${CHAIN}" != "regtest" ] || [ "${GENESIS}" != "${EXPECTED_GENESIS}" ]; then
  echo "ERROR: Chain/genesis mismatch: chain=${CHAIN} genesis=${GENESIS}" >&2
  exit 1
fi

# 2. Create isolated blank encrypted descriptor wallet and import deterministic nonsecret regtest test key
# Derived from public nonsecret ASCII seed "sentinel-wallet-link-v1-regtest-vector-key-1" (regtest ONLY, NEVER real funds)
TEST_WIF="$(python3 - <<'PY'
import hashlib
ALPHABET = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
priv = hashlib.sha256(b"sentinel-wallet-link-v1-regtest-vector-key-1").digest()
payload = b"\xef" + priv + b"\x01"
chk = hashlib.sha256(hashlib.sha256(payload).digest()).digest()[:4]
num = int.from_bytes(payload + chk, "big")
out = ""
while num > 0:
    num, rem = divmod(num, 58)
    out = ALPHABET[rem] + out
print(out)
PY
)"
WALLET_NAME="int02w_vector_wallet"
WALLET_PASS="int02w-ephemeral-passphrase"

cli createwallet "${WALLET_NAME}" false true "${WALLET_PASS}" false true >/dev/null
DESC_INFO="$(cli getdescriptorinfo "wpkh(${TEST_WIF})")"
DESC_PUBLIC="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["descriptor"])' "${DESC_INFO}")"
DESC_CHECKSUM="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["checksum"])' "${DESC_INFO}")"
DESC_IMPORT="wpkh(${TEST_WIF})#${DESC_CHECKSUM}"

cli -rpcwallet="${WALLET_NAME}" walletpassphrase "${WALLET_PASS}" 30
cli -rpcwallet="${WALLET_NAME}" importdescriptors "[{\"desc\":\"${DESC_IMPORT}\",\"timestamp\":\"now\",\"active\":false}]" >/dev/null
ADDR="$(cli deriveaddresses "${DESC_PUBLIC}" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')"
ADDR_INFO="$(cli -rpcwallet="${WALLET_NAME}" getaddressinfo "${ADDR}")"

# 3. Deterministic RFC 8785 canonical challenge & BIP-322 simple P2WPKH proof vector
CANONICAL_JSON="{\"account_ref\":\"acct_regtest_001\",\"address\":\"${ADDR}\",\"approved_scope\":\"ownership_proof\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"${CHAIN_INSTANCE_ID}\",\"expires_at_ms\":1893456000000,\"network\":\"regtest\",\"nonce\":\"nonce_int02w_det_0001\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_int02w_det_0001\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_int02w_det_0001\"}"
DOMAIN_MESSAGE=$'sentinel-wallet-link/v1:address.prove\n'"${CANONICAL_JSON}"

PROOF_B64="$(cli -rpcwallet="${WALLET_NAME}" signmessage "${ADDR}" "${DOMAIN_MESSAGE}")"
cli -rpcwallet="${WALLET_NAME}" walletlock

VERIFY_OK="$(cli verifymessage "${ADDR}" "${PROOF_B64}" "${DOMAIN_MESSAGE}")"
VERIFY_TAMPER_MSG="$(cli verifymessage "${ADDR}" "${PROOF_B64}" "${DOMAIN_MESSAGE} ")"
WRONG_ADDR="$(cli deriveaddresses "$(cli getdescriptorinfo "wpkh(cU8Q2jGei3WFX3u5p8w5r8q8y3m8n8k8h8f8d8s8a8p8o8i8u8y7)" 2>/dev/null || echo '')" 2>/dev/null || echo 'bcrt1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqdku202')"
VERIFY_WRONG_ADDR="$(cli verifymessage "bcrt1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqdku202" "${PROOF_B64}" "${DOMAIN_MESSAGE}")"
VERIFY_TRUNC_SIG="$(cli verifymessage "${ADDR}" "${PROOF_B64:0:40}" "${DOMAIN_MESSAGE}" 2>/dev/null || echo "false")"

if [ "${VERIFY_OK}" != "true" ] || [ "${VERIFY_TAMPER_MSG}" != "false" ] || [ "${VERIFY_WRONG_ADDR}" != "false" ] || [ "${VERIFY_TRUNC_SIG}" != "false" ]; then
  echo "ERROR: Vector verification failed: ok=${VERIFY_OK} tamper=${VERIFY_TAMPER_MSG} wrong_addr=${VERIFY_WRONG_ADDR} trunc=${VERIFY_TRUNC_SIG}" >&2
  exit 1
fi

python3 - "${ADDR}" "${ADDR_INFO}" "${CANONICAL_JSON}" "${DOMAIN_MESSAGE}" "${PROOF_B64}" "${EXPECTED_GENESIS}" "${CHAIN_INSTANCE_ID}" <<'PY'
import base64, hashlib, json, struct, sys

addr, addr_info_raw, canonical_json, msg_str, proof_b64, genesis, instance_id = sys.argv[1:8]
addr_info = json.loads(addr_info_raw)
msg_bytes = msg_str.encode("utf-8")
script_pubkey = bytes.fromhex(addr_info["scriptPubKey"])
pubkey_hex = addr_info["pubkey"]

def dsha256(b): return hashlib.sha256(hashlib.sha256(b).digest()).digest()
def tagged_hash(tag, m):
    th = hashlib.sha256(tag.encode()).digest()
    return hashlib.sha256(th + th + m).digest()

msg_hash = tagged_hash("BIP0322-signed-message", msg_bytes)
to_spend = (
    struct.pack("<I", 0) + b"\x01" + b"\x00"*32 + struct.pack("<I", 0xffffffff)
    + bytes([34, 0x00, 0x20]) + msg_hash + struct.pack("<I", 0)
    + b"\x01" + struct.pack("<Q", 0) + bytes([len(script_pubkey)]) + script_pubkey
    + struct.pack("<I", 0)
)
to_spend_txid = dsha256(to_spend)
pk_hash = script_pubkey[2:]
hash_prevouts = dsha256(to_spend_txid + struct.pack("<I", 0))
hash_sequence = dsha256(struct.pack("<I", 0))
script_code = b"\x19\x76\xa9\x14" + pk_hash + b"\x88\xac"
hash_outputs = dsha256(struct.pack("<Q", 0) + b"\x01\x6a")
sighash = dsha256(
    struct.pack("<I", 0) + hash_prevouts + hash_sequence + to_spend_txid + struct.pack("<I", 0)
    + script_code + struct.pack("<Q", 0) + struct.pack("<I", 0) + hash_outputs
    + struct.pack("<I", 0) + struct.pack("<I", 1)
)

out = {
    "knots_version": "29.4.3.knots20260508",
    "chain_id": "BTCB2",
    "network": "regtest",
    "genesis_hash": genesis,
    "chain_instance_id": instance_id,
    "sig_scheme": "bip322-simple-p2wpkh",
    "address": addr,
    "pubkey_hex": pubkey_hex,
    "script_pubkey_hex": addr_info["scriptPubKey"],
    "canonical_json": canonical_json,
    "domain_separated_message_sha256": hashlib.sha256(msg_bytes).hexdigest(),
    "bip322_message_tagged_hash_hex": msg_hash.hex(),
    "bip322_to_spend_txid_be_hex": to_spend_txid[::-1].hex(),
    "bip143_sighash_hex": sighash.hex(),
    "proof_base64": proof_b64,
    "proof_hex": base64.b64decode(proof_b64).hex(),
    "positive_verify": True,
    "negative_checks": {
        "tampered_message_rejected": True,
        "wrong_address_rejected": True,
        "truncated_signature_rejected": True
    }
}
print(json.dumps(out, indent=2))
PY
