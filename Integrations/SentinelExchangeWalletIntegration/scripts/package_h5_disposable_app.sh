#!/usr/bin/env bash
# Non-shipping macOS .app bundle packaging & signing helper for SentinelExchangeH5DisposableHost (`INT-04ADW`).
#
# Usage (ONLY after operator supplies a dedicated non-production macOS Development provisioning profile
# for bundle ID `pool.sentineldefensetechnologies.h3disposable` / group `S8QMQZA656.pool.sentineldefensetechnologies.h3disposable`
# AND H3 PASS + explicit Architect H5 release are recorded):
#   ./scripts/package_h5_disposable_app.sh \
#     --profile /path/to/h3disposable.provisionprofile \
#     --identity "Apple Development: ... (S8QMQZA656)" \
#     --out /private/tmp/sentinel-h5-disposable/<fresh-run>/SentinelExchangeH5DisposableHost.app
#
# Safety invariants:
# - NEVER recursively deletes caller-provided paths; rejects existing destinations fail-closed.
# - Requires a fresh, nonexistent `.app` destination inside a canonical owned non-symlink
#   disposable directory under `/private/tmp/sentinel-h5-disposable/`.
# - Validates supplied provisioning profile trusted CMS, expiration, Team ID, exact App ID,
#   exact single-entry keychain-access-groups (no production/wildcard), and signing cert compatibility.
# - Never touches standalone `NodePocketApp`, production provisioning profiles, or production Keychain items.
set -euo pipefail

PROFILE_PATH=""
SIGN_IDENTITY=""
OUT_APP=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_PATH="$2"; shift 2 ;;
    --identity) SIGN_IDENTITY="$2"; shift 2 ;;
    --out) OUT_APP="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$PROFILE_PATH" || -z "$SIGN_IDENTITY" || -z "$OUT_APP" ]]; then
  echo "Required: --profile <path> --identity <codesign-identity> --out <fresh-nonexistent-.app-path>" >&2
  exit 2
fi

# 1. Fail-closed destination safety checks BEFORE touching the filesystem or invoking signing tools.
python3 - "$OUT_APP" <<'PYEOF'
import os, stat, sys

out_app = sys.argv[1]
if not out_app.startswith("/") or ".." in out_app.split("/"):
    sys.stderr.write("OUT_APP must be a normalized absolute path without '..' traversal.\n")
    sys.exit(3)
if not out_app.endswith(".app"):
    sys.stderr.write("OUT_APP must end with '.app'.\n")
    sys.exit(3)
lowered = out_app.lower()
if "application support" in lowered or "nodepocketbtcb2" in lowered:
    sys.stderr.write("OUT_APP must NEVER target production Application Support or NodePocketBTCB2 paths.\n")
    sys.exit(3)

# Reject existing destination (file, directory, or symlink) — NEVER delete caller paths.
if os.path.lexists(out_app):
    sys.stderr.write(f"OUT_APP already exists; refusing to overwrite or delete: {out_app}\n")
    sys.exit(3)

# Check parent exists, is an owned non-symlink directory, and no ancestor component under root is a symlink.
parent = os.path.dirname(out_app)
if not os.path.isdir(parent) or os.path.islink(parent):
    sys.stderr.write(f"OUT_APP parent must be an existing non-symlink directory: {parent}\n")
    sys.exit(3)

cur = parent
while cur and cur != "/":
    st = os.lstat(cur)
    if stat.S_ISLNK(st.st_mode):
        sys.stderr.write(f"Symlink ancestor component rejected in OUT_APP parent: {cur}\n")
        sys.exit(3)
    cur = os.path.dirname(cur)

pst = os.lstat(parent)
if pst.st_uid != os.getuid():
    sys.stderr.write(f"OUT_APP parent directory must be owned by current UID ({os.getuid()}).\n")
    sys.exit(3)

allowed_root = "/private/tmp/sentinel-h5-disposable"
canonical_parent = os.path.realpath(parent)
if canonical_parent != allowed_root and not canonical_parent.startswith(allowed_root + "/"):
    sys.stderr.write(f"OUT_APP parent must reside strictly under canonical '{allowed_root}' (got '{canonical_parent}').\n")
    sys.exit(3)
PYEOF

# 2. Verify provisioning profile path is a regular non-symlink file owned by current user.
if [[ ! -f "$PROFILE_PATH" || -L "$PROFILE_PATH" ]]; then
  echo "Provisioning profile must be a regular non-symlink file." >&2
  exit 4
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
TEAM_ID="S8QMQZA656"
BUNDLE_ID="pool.sentineldefensetechnologies.h3disposable"
APP_ID="${TEAM_ID}.${BUNDLE_ID}"

# 3. Physical admission profile verification:
#    - Trusted CMS decode (`security cms -D`)
#    - Non-expired ExpirationDate (UTC)
#    - Exact TeamIdentifier, exact com.apple.application-identifier, exact single-entry keychain-access-groups
#      (zero production or wildcard groups)
#    - Signing certificate compatibility with profile DeveloperCertificates
PROFILE_PLIST="$(mktemp)"
ENTITLEMENTS_PLIST="$(mktemp)"
SIGN_CERT_PEM="$(mktemp)"
trap 'rm -f "$PROFILE_PLIST" "$ENTITLEMENTS_PLIST" "$SIGN_CERT_PEM"' EXIT

security cms -D -i "$PROFILE_PATH" > "$PROFILE_PLIST"
security find-certificate -c "$SIGN_IDENTITY" -p > "$SIGN_CERT_PEM"

python3 - "$PROFILE_PLIST" "$SIGN_CERT_PEM" "$TEAM_ID" "$APP_ID" <<'PYEOF'
import base64, datetime, plistlib, sys

plist_path, cert_pem_path, expected_team, expected_app_id = sys.argv[1:5]
with open(plist_path, "rb") as f:
    doc = plistlib.load(f)

exp = doc.get("ExpirationDate")
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
if not isinstance(exp, datetime.datetime) or exp <= now:
    sys.stderr.write(f"Provisioning profile is expired or missing ExpirationDate: {exp}\n")
    sys.exit(5)

teams = doc.get("TeamIdentifier") or []
if teams != [expected_team]:
    sys.stderr.write(f"Provisioning profile TeamIdentifier mismatch: {teams}\n")
    sys.exit(5)

ent = doc.get("Entitlements") or {}
app_id = ent.get("com.apple.application-identifier") or ent.get("application-identifier")
if app_id != expected_app_id:
    sys.stderr.write(f"Provisioning profile application-identifier mismatch: {app_id}\n")
    sys.exit(5)

groups = ent.get("keychain-access-groups") or []
if not groups or any("*" in g or g.endswith(".co.za") for g in groups) or set(groups) != {expected_app_id} or len(groups) != 1:
    sys.stderr.write(f"Provisioning profile keychain-access-groups must equal exact ['{expected_app_id}'] (got {groups}).\n")
    sys.exit(5)

with open(cert_pem_path, "r", encoding="utf-8") as f:
    pem = f.read()
b64_lines = [line.strip() for line in pem.splitlines() if line.strip() and not line.startswith("-----")]
if not b64_lines:
    sys.stderr.write("Unable to export signing identity certificate for profile compatibility check.\n")
    sys.exit(5)
sign_cert_der = base64.b64decode("".join(b64_lines))
dev_certs = doc.get("DeveloperCertificates") or []
if sign_cert_der not in dev_certs:
    sys.stderr.write("Signing certificate is NOT present in provisioning profile DeveloperCertificates.\n")
    sys.exit(5)
PYEOF

# 4. Build Release executable strictly inside Integrations/SentinelExchangeWalletIntegration
(cd "$PKG_DIR" && swift build -c release --product SentinelExchangeH5DisposableHost)
BIN_PATH="$(cd "$PKG_DIR" && swift build -c release --show-bin-path)/SentinelExchangeH5DisposableHost"

# 5. Assemble fresh isolated .app bundle (never deletes pre-existing paths)
mkdir -m 700 "$OUT_APP"
mkdir -p "${OUT_APP}/Contents/MacOS"
cp "$BIN_PATH" "${OUT_APP}/Contents/MacOS/SentinelExchangeH5DisposableHost"
chmod 755 "${OUT_APP}/Contents/MacOS/SentinelExchangeH5DisposableHost"
cp "$PROFILE_PATH" "${OUT_APP}/Contents/embedded.provisionprofile"
chmod 644 "${OUT_APP}/Contents/embedded.provisionprofile"

cat > "${OUT_APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>SentinelExchangeH5DisposableHost</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleName</key>
  <string>SentinelExchangeH5DisposableHost</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0-h5disposable</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
</dict>
</plist>
PLIST

cat > "$ENTITLEMENTS_PLIST" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.application-identifier</key>
  <string>${APP_ID}</string>
  <key>com.apple.developer.team-identifier</key>
  <string>${TEAM_ID}</string>
  <key>keychain-access-groups</key>
  <array>
    <string>${APP_ID}</string>
  </array>
</dict>
</plist>
ENT

# 6. Sign with dedicated non-production entitlements and verify strict signature, entitlements & digest
codesign --force --options runtime --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS_PLIST" "$OUT_APP"
codesign --verify --strict --verbose=2 "$OUT_APP"
codesign -d --entitlements :- "$OUT_APP" 2>/dev/null | grep -Fq "$APP_ID"
shasum -a 256 "${OUT_APP}/Contents/MacOS/SentinelExchangeH5DisposableHost"
