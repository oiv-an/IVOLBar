#!/bin/zsh
# Public release of IVOL Bar (same flow as VideoLog): Developer ID + hardened runtime +
# notarization. Does NOT install anything and does NOT touch the running app / LaunchAgent.
#
#   scripts/release.sh          build → sign → notarize (waits up to ~4.5 min) → staple → zip
#   scripts/release.sh finish   after a slow notarization: staple the app, make the zip
#
# Output: dist/IVOL-Bar-<ver>-macOS-arm64.zip — asset for the in-app updater (GitHub Releases).
# Publish separately:
#   gh release create v<ver> dist/IVOL-Bar-<ver>-macOS-arm64.zip --repo oiv-an/IVOLBar --notes "..."
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"
IDENTITY="${IDENTITY:-Developer ID Application: ivan Olyanskiy (DS7F734RRM)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-ivol-notary}"
DIST="$ROOT/dist"
APP="$DIST/IVOL Bar.app"
T() { /usr/bin/timeout -k 5 "$@"; }

version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"; }
make_zip() {
  local zip="$DIST/IVOL-Bar-$(version)-macOS-arm64.zip"
  rm -f "$zip"
  ditto -c -k --keepParent "$APP" "$zip"
  shasum -a 256 "$zip" | sed "s|$DIST/||" > "$zip.sha256"
  echo "Update zip: $zip"
}

if [[ "${1:-}" == "finish" ]]; then
  T 60 xcrun stapler staple "$APP"
  make_zip
  T 30 spctl -a -vvv "$APP" || true
  exit 0
fi

rm -rf "$APP"
mkdir -p "$DIST"
IVOL_BUILD_DIR="$DIST" IVOL_SIGN_IDENTITY="$IDENTITY" /bin/zsh "$ROOT/build.sh"
[[ "$(lipo -archs "$APP/Contents/MacOS/IVOLBar")" == arm64 ]] || { print -u2 'Not arm64'; exit 1; }
# Keep the output in a variable: piping into `grep -q` exits early and trips pipefail.
SIGNING="$(codesign -dv "$APP" 2>&1)"
if [[ "$SIGNING" != *'flags=0x10000(runtime)'* ]]; then
  print -u2 'Hardened runtime missing'
  exit 1
fi

echo "== Notarize (profile $NOTARY_PROFILE)"
SUBMIT="$DIST/notarize-$(version).zip"
rm -f "$SUBMIT"
ditto -c -k --keepParent "$APP" "$SUBMIT"
if T 280 xcrun notarytool submit "$SUBMIT" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 270s; then
  rm -f "$SUBMIT"
  T 60 xcrun stapler staple "$APP"
  make_zip
  T 30 spctl -a -vvv "$APP" || true
else
  echo "Notarization not finished yet. Check: xcrun notarytool history --keychain-profile $NOTARY_PROFILE"
  echo "When status is Accepted, run: scripts/release.sh finish"
  exit 4
fi
