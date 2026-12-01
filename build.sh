#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
OUT="${IVOL_BUILD_DIR:-$ROOT/build}"
OUT="${OUT:A}"
APP="$OUT/IVOL Bar.app"
VERSION="0.1.5"
BUILD="6"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$OUT/modules"
xcrun clang -mmacosx-version-min=27.0 -fobjc-arc -fmodules -c "$ROOT/Sources/Visibility.m" -o "$OUT/Visibility.o"
xcrun swiftc -swift-version 5 -O -module-cache-path "$OUT/modules" -import-objc-header "$ROOT/Sources/Visibility.h" \
  "$ROOT/Sources/main.swift" "$ROOT/Sources/HostedItems.swift" "$ROOT/Sources/Autostart.swift" \
  "$ROOT/Sources/Updater.swift" "$ROOT/Sources/AppMover.swift" "$OUT/Visibility.o" \
  -framework AppKit -framework ApplicationServices -o "$APP/Contents/MacOS/IVOLBar"
/usr/bin/python3 - "$APP" "$VERSION" "$BUILD" <<'PY'
import plistlib,sys
from pathlib import Path
p=Path(sys.argv[1])/'Contents/Info.plist'
p.write_bytes(plistlib.dumps({'CFBundleIdentifier':'pro.ivol.bar','CFBundleName':'IVOL Bar','CFBundleDisplayName':'IVOL Bar','CFBundleExecutable':'IVOLBar','CFBundlePackageType':'APPL','CFBundleShortVersionString':sys.argv[2],'CFBundleVersion':sys.argv[3],'LSUIElement':True,'LSMinimumSystemVersion':'27.0','NSHighResolutionCapable':True,'NSAccessibilityUsageDescription':'Определение расположения значков для скрытия только средней группы.'}))
PY
# Same Developer ID as public releases (scripts/release.sh, like VideoLog): macOS keeps the
# Accessibility permission across local rebuilds AND in-app updates from GitHub Releases.
DEVID="Developer ID Application: ivan Olyanskiy (DS7F734RRM)"
IDENTITY="${IVOL_SIGN_IDENTITY:-$DEVID}"
if [[ "$IDENTITY" != "-" ]] && ! security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\""; then
  print -u2 "WARN: identity '$IDENTITY' not found, ad-hoc signing (Accessibility may reset)"
  IDENTITY="-"
fi
if [[ "$IDENTITY" == Developer\ ID* ]]; then
  /usr/bin/timeout -k 5 120 codesign --force --options runtime --timestamp --sign "$IDENTITY" --identifier pro.ivol.bar "$APP"
else
  codesign --force --sign "$IDENTITY" --identifier pro.ivol.bar "$APP"
fi
codesign --verify --deep --strict "$APP"
printf '\nBuilt: %s (%s, signed: %s)\n' "$APP" "$VERSION" "$IDENTITY"
