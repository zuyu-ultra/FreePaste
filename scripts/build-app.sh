#!/bin/bash
set -euo pipefail
MICA_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MICA_OUTPUT="${MICA_OUTPUT:-$HOME/Library/Caches/Mica/Build}"
mkdir -p "$MICA_OUTPUT"
python3 "$MICA_ROOT/scripts/generate-project.py"
xcrun swift "$MICA_ROOT/scripts/make-icon.swift" "$MICA_ROOT"
iconutil -c icns "$MICA_ROOT/Resources/AppIcon.iconset" -o "$MICA_ROOT/Resources/AppIcon.icns"
xcodebuild -project "$MICA_ROOT/Mica.xcodeproj" -scheme Mica -configuration Release \
    -derivedDataPath "$MICA_OUTPUT/DerivedData" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO build > "$MICA_OUTPUT/build.log" 2>&1 || { tail -80 "$MICA_OUTPUT/build.log"; exit 1; }
MICA_APP="$MICA_OUTPUT/FreePaste.app"
if [[ -e "$MICA_APP" ]]; then
    MICA_EXISTING_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$MICA_APP/Contents/Info.plist")"
    [[ "$MICA_EXISTING_ID" == "local.joey.mica" ]] || { echo "Refusing to overwrite an unrelated app" >&2; exit 1; }
    rm -rf "$MICA_APP"
fi
ditto "$MICA_OUTPUT/DerivedData/Build/Products/Release/Mica.app" "$MICA_APP"
cp "$MICA_ROOT/Resources/AppIcon.icns" "$MICA_APP/Contents/Resources/AppIcon.icns"
/usr/bin/xattr -cr "$MICA_APP"
MICA_SIGN_ID="${MICA_SIGN_ID:-Apple Development: zhuyu wang (AST6B57TM6)}"
codesign --force --options runtime --sign "$MICA_SIGN_ID" "$MICA_APP"
codesign --verify --deep --strict "$MICA_APP"
lipo -info "$MICA_APP/Contents/MacOS/Mica"
printf 'Built: %s\n' "$MICA_APP"
