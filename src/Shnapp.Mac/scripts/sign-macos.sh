#!/usr/bin/env bash
# Signing hook for the macOS app. Runs after build-app.sh and before package-dmg.sh.
#
# Until SHNAPP_CODESIGN_IDENTITY is set, this does nothing and the bundle stays ad-hoc signed.
#
# TODO(signing), when Developer ID signing is configured:
#   - Hardened runtime needs entitlements for the camera and microphone
#     (com.apple.security.device.camera, com.apple.security.device.audio-input),
#     or capture fails at runtime. Add them with --entitlements.
#   - Sign nested code (the bridge dylib) before the app; replace --deep with explicit signing.
#   - Notarize the DMG with `xcrun notarytool submit ... --wait` and staple it.
set -euo pipefail

app="${1:?Pass the path to Shnapp.app.}"
test -d "$app"

identity="${SHNAPP_CODESIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  echo 'Signing is not configured; Shnapp.app stays ad-hoc signed.'
  exit 0
fi

codesign --force --deep --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
