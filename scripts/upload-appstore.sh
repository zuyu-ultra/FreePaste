#!/bin/bash
set -euo pipefail
MICA_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAS_OUT="${MAS_OUT:-$HOME/Library/Caches/Mica/AppStore}"
ARCHIVE="$MAS_OUT/FreePaste.xcarchive"
EXPORT_DIR="$MAS_OUT/Export"
mkdir -p "$MAS_OUT"
rm -rf "$ARCHIVE" "$EXPORT_DIR"

python3 "$MICA_ROOT/scripts/generate-project.py"
xcrun swift "$MICA_ROOT/scripts/make-icon.swift" "$MICA_ROOT"
iconutil -c icns "$MICA_ROOT/Resources/AppIcon.iconset" -o "$MICA_ROOT/Resources/AppIcon.icns"

echo "=== Archiving FreePasteMAS (Sandboxed Mac App Store Edition) ==="
xcodebuild -project "$MICA_ROOT/Mica.xcodeproj" \
    -scheme FreePasteMAS \
    -configuration Release \
    -archivePath "$ARCHIVE" \
    -derivedDataPath "$MAS_OUT/DerivedData" \
    -allowProvisioningUpdates \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    archive

echo "=== Verifying Archive Sandbox & Entitlements ==="
APP_IN_ARCHIVE="$ARCHIVE/Products/Applications/FreePaste.app"
codesign -dvvv "$APP_IN_ARCHIVE" 2>&1 | grep -E "Identifier=|Authority|TeamIdentifier" || true
codesign -d --entitlements - "$APP_IN_ARCHIVE" 2>&1 | grep -E "app-sandbox|user-selected" || true
lipo -info "$APP_IN_ARCHIVE/Contents/MacOS/FreePaste"

if [[ "${UPLOAD:-1}" == "1" ]]; then
    echo "=== Uploading to App Store Connect ==="
    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE" \
        -exportPath "$EXPORT_DIR" \
        -exportOptionsPlist "$MICA_ROOT/scripts/ExportOptions-AppStore.plist" \
        -allowProvisioningUpdates
fi
echo "Done: $ARCHIVE"
