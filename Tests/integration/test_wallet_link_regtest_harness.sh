#!/usr/bin/env bash
set -euo pipefail

# Isolated disposable BTCB2/regtest harness for sentinel-wallet-link/v1 (INT-02RW).
# - Uses pinned Bitcoin Knots v29.4.3.knots20260508 binaries.
# - Separate ephemeral /tmp datadir, non-colliding RPC port, -listen=0 -noconnect.
# - Never touches ~/Library/Application Support/NodePocketBTCB2, port 8332, Keychain, or mainnet.
# - Cross-verifies BOTH historical vectors (Exchange INT-02E & Wallet INT-02W) unchanged at the cryptographic layer.
# - Mines a positive-height (height=1) checkpoint block on the isolated regtest ledger and verifies
#   a canonical INT-02R vector (wallet_address/scope, bip322-simple-p2wpkh-v0, proof_b64, 64-hex checkpoint anchor).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
KNOTS_BIN_DIR="${SENTINEL_KNOTS_BIN_DIR:-${ROOT_DIR}/.cache/bitcoin-29.4.3.knots20260508/bin}"
BITCOIND="${KNOTS_BIN_DIR}/bitcoind"
BITCOIN_CLI="${KNOTS_BIN_DIR}/bitcoin-cli"
RPC_PORT="${SENTINEL_REGTEST_RPC_PORT:-28443}"
EXPECTED_GENESIS="0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"
CHECKPOINT_HEIGHT=1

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

# 2. Cross-verify BOTH historical vectors unchanged at the cryptographic layer on pinned Knots 29.4.3
HIST_EXCHANGE_ADDR="bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw"
HIST_EXCHANGE_MSG=$'sentinel-wallet-link/v1:address.prove\n{"account_ref":"acctref_0123456789abcdef01234567","chain_id":"BTCB2","chain_instance_id":"4749eb8b297ca1304cf861dad2dad64389168e45a30af331f5be262fa27822b0","expires_at_ms":1765700300000,"network":"regtest","nonce":"00112233445566778899aabbccddeeff","operation":"address.prove","origin":"https://exchange.sentineldefensetechnologies.co.za","pairing_id":"pair_000102030405060708090a0b0c0d0e0f","protocol":"sentinel-wallet-link/v1","purpose":"OWNERSHIP_PROOF_NOT_SPEND","request_id":"req_0102030405060708090a0b0c","scope":"ownership_proof","wallet_address":"bcrt1ql3e9pgs3mmwuwrh95fecme0s0qtn2880hlwwpw"}'
HIST_EXCHANGE_PROOF="AkgwRQIhANbU3VEfXHAakSYhdOsyl7l7Zwdc+Dsvzp206e6iIQ4yAiBwCHrqTOMH6Ht16uyZ4gMeUzQjIUf0SLPoa/okjX6pJQEhA081W9y3zAr3KO88zrlhXZBoS7Wyyl+FmrDwtwQHWHGq"

HIST_WALLET_ADDR="bcrt1qpn8ezw43cl3nt25v4ff04nceg00xd7rh0g5mur"
HIST_WALLET_MSG=$'sentinel-wallet-link/v1:address.prove\n{"account_ref":"acct_regtest_001","address":"bcrt1qpn8ezw43cl3nt25v4ff04nceg00xd7rh0g5mur","approved_scope":"ownership_proof","chain_id":"BTCB2","chain_instance_id":"btcb2-regtest-genesis-0f9188f13cb7b2c7","expires_at_ms":1893456000000,"network":"regtest","nonce":"nonce_int02w_det_0001","operation":"address.prove","origin":"https://exchange.sentineldefensetechnologies.co.za","pairing_id":"pair_int02w_det_0001","protocol":"sentinel-wallet-link/v1","purpose":"OWNERSHIP_PROOF_NOT_SPEND","request_id":"req_int02w_det_0001"}'
HIST_WALLET_PROOF="AkcwRAIgHxdMqeslffZ/FvagneGK1oFaUTqwY/xPuxLLvAyOotkCIEbId+nHeaeBLVv/Appt3u1+g3nT3wjStkHnVihdSeYgASEDrHi35KQm5FARmcm2KGrMcsR2eNUGD7iLyg8QtJe2+5U="

HIST_EXCHANGE_OK="$(cli verifymessage "${HIST_EXCHANGE_ADDR}" "${HIST_EXCHANGE_PROOF}" "${HIST_EXCHANGE_MSG}")"
HIST_EXCHANGE_TAMPER="$(cli verifymessage "${HIST_EXCHANGE_ADDR}" "${HIST_EXCHANGE_PROOF}" "${HIST_EXCHANGE_MSG} ")"
HIST_WALLET_OK="$(cli verifymessage "${HIST_WALLET_ADDR}" "${HIST_WALLET_PROOF}" "${HIST_WALLET_MSG}")"
HIST_WALLET_TAMPER="$(cli verifymessage "${HIST_WALLET_ADDR}" "${HIST_WALLET_PROOF}" "${HIST_WALLET_MSG} ")"

if [ "${HIST_EXCHANGE_OK}" != "true" ] || [ "${HIST_EXCHANGE_TAMPER}" != "false" ] || [ "${HIST_WALLET_OK}" != "true" ] || [ "${HIST_WALLET_TAMPER}" != "false" ]; then
  echo "ERROR: Historical vector cross-verification failed: exch_ok=${HIST_EXCHANGE_OK} exch_tamper=${HIST_EXCHANGE_TAMPER} wal_ok=${HIST_WALLET_OK} wal_tamper=${HIST_WALLET_TAMPER}" >&2
  exit 1
fi

# 3. Create isolated blank encrypted descriptor wallet and import deterministic nonsecret regtest test key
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
WALLET_NAME="int02rw_vector_wallet"
WALLET_PASS="int02rw-ephemeral-passphrase"

cli createwallet "${WALLET_NAME}" false true "${WALLET_PASS}" false true >/dev/null
DESC_INFO="$(cli getdescriptorinfo "wpkh(${TEST_WIF})")"
DESC_PUBLIC="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["descriptor"])' "${DESC_INFO}")"
DESC_CHECKSUM="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["checksum"])' "${DESC_INFO}")"
DESC_IMPORT="wpkh(${TEST_WIF})#${DESC_CHECKSUM}"

cli -rpcwallet="${WALLET_NAME}" walletpassphrase "${WALLET_PASS}" 30
cli -rpcwallet="${WALLET_NAME}" importdescriptors "[{\"desc\":\"${DESC_IMPORT}\",\"timestamp\":\"now\",\"active\":false}]" >/dev/null
ADDR="$(cli deriveaddresses "${DESC_PUBLIC}" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')"
ADDR_INFO="$(cli -rpcwallet="${WALLET_NAME}" getaddressinfo "${ADDR}")"

# 4. Mine positive checkpoint height (height=1) on isolated regtest ledger to derive real 64-hex chain_instance_id
cli generatetoaddress "${CHECKPOINT_HEIGHT}" "${ADDR}" >/dev/null
CHAIN_INSTANCE_ID="$(cli getblockhash "${CHECKPOINT_HEIGHT}")"

# 5. Deterministic INT-02R RFC 8785 canonical 14-key challenge (wallet_address, scope) & BIP-322 simple P2WPKH proof
CANONICAL_JSON="{\"account_ref\":\"acct_regtest_001\",\"chain_id\":\"BTCB2\",\"chain_instance_id\":\"${CHAIN_INSTANCE_ID}\",\"expires_at_ms\":1893456000000,\"network\":\"regtest\",\"nonce\":\"nonce_int02rw_det_0001\",\"operation\":\"address.prove\",\"origin\":\"https://exchange.sentineldefensetechnologies.co.za\",\"pairing_id\":\"pair_int02rw_det_0001\",\"protocol\":\"sentinel-wallet-link/v1\",\"purpose\":\"OWNERSHIP_PROOF_NOT_SPEND\",\"request_id\":\"req_int02rw_det_0001\",\"scope\":\"ownership_proof\",\"wallet_address\":\"${ADDR}\"}"
DOMAIN_MESSAGE=$'sentinel-wallet-link/v1:address.prove\n'"${CANONICAL_JSON}"

PROOF_B64="$(cli -rpcwallet="${WALLET_NAME}" signmessage "${ADDR}" "${DOMAIN_MESSAGE}")"
cli -rpcwallet="${WALLET_NAME}" walletlock

VERIFY_OK="$(cli verifymessage "${ADDR}" "${PROOF_B64}" "${DOMAIN_MESSAGE}")"
VERIFY_TAMPER_MSG="$(cli verifymessage "${ADDR}" "${PROOF_B64}" "${DOMAIN_MESSAGE} ")"
VERIFY_WRONG_ADDR="$(cli verifymessage "bcrt1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqdku202" "${PROOF_B64}" "${DOMAIN_MESSAGE}")"
VERIFY_TRUNC_SIG="$(cli verifymessage "${ADDR}" "${PROOF_B64:0:40}" "${DOMAIN_MESSAGE}" 2>/dev/null || echo "false")"

if [ "${VERIFY_OK}" != "true" ] || [ "${VERIFY_TAMPER_MSG}" != "false" ] || [ "${VERIFY_WRONG_ADDR}" != "false" ] || [ "${VERIFY_TRUNC_SIG}" != "false" ]; then
  echo "ERROR: INT-02R vector verification failed: ok=${VERIFY_OK} tamper=${VERIFY_TAMPER_MSG} wrong_addr=${VERIFY_WRONG_ADDR} trunc=${VERIFY_TRUNC_SIG}" >&2
  exit 1
fi

python3 - "${ADDR}" "${ADDR_INFO}" "${CANONICAL_JSON}" "${DOMAIN_MESSAGE}" "${PROOF_B64}" "${EXPECTED_GENESIS}" "${CHECKPOINT_HEIGHT}" "${CHAIN_INSTANCE_ID}" <<'PY'
import base64, hashlib, json, struct, sys

addr, addr_info_raw, canonical_json, msg_str, proof_b64, genesis, cp_height, instance_id = sys.argv[1:9]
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
    "historical_cross_verification": {
        "exchange_int02e_vector_verified": True,
        "exchange_int02e_tamper_rejected": True,
        "wallet_int02w_vector_verified": True,
        "wallet_int02w_tamper_rejected": True
    },
    "canonical_int02r_vector": {
        "protocol": "sentinel-wallet-link/v1",
        "chain_id": "BTCB2",
        "network": "regtest",
        "genesis_hash": genesis,
        "checkpoint_height": int(cp_height),
        "chain_instance_id": instance_id,
        "sig_scheme": "bip322-simple-p2wpkh-v0",
        "address": addr,
        "pubkey_hex": pubkey_hex,
        "script_pubkey_hex": addr_info["scriptPubKey"],
        "canonical_json": canonical_json,
        "domain_separated_message_sha256": hashlib.sha256(msg_bytes).hexdigest(),
        "bip322_message_tagged_hash_hex": msg_hash.hex(),
        "bip322_to_spend_txid_be_hex": to_spend_txid[::-1].hex(),
        "bip143_sighash_hex": sighash.hex(),
        "proof_b64": proof_b64,
        "proof_hex": base64.b64decode(proof_b64).hex(),
        "positive_verify": True,
        "negative_checks": {
            "tampered_message_rejected": True,
            "wrong_address_rejected": True,
            "truncated_signature_rejected": True
        }
    }
}
print(json.dumps(out, indent=2))
PY
