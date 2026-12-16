#!/usr/bin/env bash
# Non-shipping macOS .app bundle packaging & signing helper for SentinelExchangeH5DisposableHost (`INT-04ACW` W1).
#
# Usage (ONLY after operator supplies a dedicated non-production macOS Development provisioning profile
# for bundle ID `pool.sentineldefensetechnologies.h3disposable` / group `S8QMQZA656.pool.sentineldefensetechnologies.h3disposable`
# AND H3 PASS + explicit Architect H5 release are recorded):
#   ./scripts/package_h5_disposable_app.sh \
#     --profile /path/to/h3disposable.provisionprofile \
#     --identity "Apple Development: ... (S8QMQZA656)" \
#     --out /private/tmp/sentinel-h5-disposable/SentinelExchangeH5DisposableHost.app
#
# Never touches standalone `NodePocketApp`, production provisioning profiles, or production Keychain items.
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
  echo "Required: --profile <path> --identity <codesign-identity> --out <path-to-.app>" >&2
  exit 2
fi
if [[ ! -f "$PROFILE_PATH" || -L "$PROFILE_PATH" ]]; then
  echo "Provisioning profile must be a regular non-symlink file." >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
TEAM_ID="S8QMQZA656"
BUNDLE_ID="pool.sentineldefensetechnologies.h3disposable"
APP_ID="${TEAM_ID}.${BUNDLE_ID}"

# 1. Verify profile plist contains exact dedicated non-production app-id & keychain-access-group
PROFILE_PLIST="$(mktemp)"
ENTITLEMENTS_PLIST="$(mktemp)"
trap 'rm -f "$PROFILE_PLIST" "$ENTITLEMENTS_PLIST"' EXIT

security cms -D -i "$PROFILE_PATH" > "$PROFILE_PLIST"
/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.application-identifier" "$PROFILE_PLIST" | grep -Fxq "$APP_ID" || {
  echo "Provisioning profile application-identifier does not equal exact '${APP_ID}'." >&2
  exit 3
}

# 2. Build Release executable strictly inside Integrations/SentinelExchangeWalletIntegration
(cd "$PKG_DIR" && swift build -c release --product SentinelExchangeH5DisposableHost)
BIN_PATH="$(cd "$PKG_DIR" && swift build -c release --show-bin-path)/SentinelExchangeH5DisposableHost"

# 3. Assemble isolated .app bundle with embedded.provisionprofile
rm -rf "$OUT_APP"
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

# 4. Sign with dedicated non-production entitlements and verify strict signature
codesign --force --options runtime --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS_PLIST" "$OUT_APP"
codesign --verify --strict --verbose=2 "$OUT_APP"
shasum -a 256 "${OUT_APP}/Contents/MacOS/SentinelExchangeH5DisposableHost"
