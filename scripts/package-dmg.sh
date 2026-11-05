#!/bin/bash
set -euo pipefail
MICA_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MICA_OUTPUT="${MICA_OUTPUT:-$HOME/Library/Caches/Mica/Build}"
MICA_APP="$MICA_OUTPUT/FreePaste.app"
[[ -d "$MICA_APP" ]] || { echo 'Run scripts/build-app.sh first' >&2; exit 1; }
MICA_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MICA_APP/Contents/Info.plist")"
MICA_STAGE="$(mktemp -d "$MICA_OUTPUT/dmg-stage.XXXXXX")"
MICA_MOUNT=""
cleanup() {
  if [[ -n "$MICA_MOUNT" ]] && mount | grep -Fq " on $MICA_MOUNT "; then
    hdiutil detach "$MICA_MOUNT" -quiet || hdiutil detach "$MICA_MOUNT" -force -quiet || true
  fi
  rm -rf "$MICA_STAGE"
}
trap cleanup EXIT
if [[ -n "${MICA_DMG:-}" ]]; then
  MICA_CHECKSUM="${MICA_DMG%.dmg}.sha256"
else
  MICA_DMG="$MICA_OUTPUT/FreePaste-$MICA_VERSION.dmg"
  MICA_CHECKSUM="$MICA_OUTPUT/SHA256SUMS.txt"
fi
MICA_PYTHON="${MICA_PYTHON:-/usr/bin/python3}"
MICA_WORK="$MICA_STAGE/payload"
mkdir -p "$MICA_WORK/.background"
ditto "$MICA_APP" "$MICA_WORK/FreePaste.app"
ln -s /Applications "$MICA_WORK/Applications"
xcrun swift "$MICA_ROOT/scripts/make-dmg-background.swift" "$MICA_WORK/.background/installer.png" "$MICA_VERSION"
# Finder background aliases need the final volume identity. Create and mount the
# writable image first, author its layout, then convert that same image to UDZO.
hdiutil create -volname "FreePaste $MICA_VERSION" -srcfolder "$MICA_WORK" -fs HFS+ -format UDRW "$MICA_STAGE/installer-rw.dmg" -quiet
MICA_MOUNT="$MICA_STAGE/mount"
mkdir "$MICA_MOUNT"
hdiutil attach "$MICA_STAGE/installer-rw.dmg" -mountpoint "$MICA_MOUNT" -nobrowse -noautoopen -quiet
"$MICA_PYTHON" "$MICA_ROOT/scripts/dmg-layout.py" "$MICA_MOUNT"
if [[ -f "$MICA_APP/Contents/Resources/AppIcon.icns" ]]; then
  cp "$MICA_APP/Contents/Resources/AppIcon.icns" "$MICA_MOUNT/.VolumeIcon.icns"
  SetFile -a C "$MICA_MOUNT"
fi
sync
hdiutil detach "$MICA_MOUNT" -quiet
MICA_MOUNT=""
hdiutil convert "$MICA_STAGE/installer-rw.dmg" -ov -format UDZO -imagekey zlib-level=9 -o "$MICA_DMG" -quiet
hdiutil verify "$MICA_DMG"
shasum -a 256 "$MICA_DMG" > "$MICA_CHECKSUM"
printf 'Packaged: %s\n' "$MICA_DMG"
