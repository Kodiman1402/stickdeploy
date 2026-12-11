#!/usr/bin/env bash
# Baut StickDeploy.app ohne Xcode-Projekt - nur mit swiftc, sips und iconutil.
#
#   bash build.sh            # Universal (arm64 + x86_64)
#   bash build.sh --arm64    # nur Apple Silicon (schneller)
#
# Ergebnis: StickDeploy.app (neben diesem Skript)
#
# Warum kein Xcode: Das Werkzeug ist ein einzelnes Fenster mit vier Quellen.
# swiftc haelt den Build in Sekunden und das Projekt bleibt frei von
# .xcodeproj-Dateien (die auf dem USB-Stick ohnehin nicht zu retten waren).

set -euo pipefail

HIER="$(cd "$(dirname "$0")" && pwd)"
APP="$HIER/StickDeploy.app"
BIN="$APP/Contents/MacOS/StickDeploy"
NUR_ARM64=0
[ "${1:-}" = "--arm64" ] && NUR_ARM64=1

echo "== StickDeploy bauen =="
echo "   Quelle: $HIER/Sources"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$HIER/Info.plist" "$APP/Contents/Info.plist"

# Emblem: das gerettete Logo, sonst ohne Bild starten.
if [ -f "$HIER/Resources/Emblem.png" ]; then
  cp "$HIER/Resources/Emblem.png" "$APP/Contents/Resources/Emblem.png"
  echo "   Emblem: ok"
else
  echo "   Emblem: fehlt (App nutzt ein System-Symbol)"
fi

swiftc \
  -O \
  -swift-version 5 \
  -target "$( [ "$NUR_ARM64" -eq 1 ] && echo arm64 || echo arm64 )-apple-macos13.0" \
  -o "$APP/Contents/MacOS/StickDeploy.arm64" \
  "$HIER"/Sources/*.swift

if [ "$NUR_ARM64" -eq 0 ]; then
  echo "   zweite Architektur: x86_64"
  swiftc \
    -O \
    -swift-version 5 \
    -target x86_64-apple-macos13.0 \
    -o "$APP/Contents/MacOS/StickDeploy.x86_64" \
    "$HIER"/Sources/*.swift
  lipo -create \
    "$APP/Contents/MacOS/StickDeploy.arm64" \
    "$APP/Contents/MacOS/StickDeploy.x86_64" \
    -output "$BIN"
  rm -f "$APP/Contents/MacOS/StickDeploy.arm64" "$APP/Contents/MacOS/StickDeploy.x86_64"
else
  mv "$APP/Contents/MacOS/StickDeploy.arm64" "$BIN"
fi
chmod +x "$BIN"

# App-Icon aus dem Emblem (16…1024 px) - nur wenn PNG vorhanden.
if [ -f "$HIER/Resources/Emblem.png" ]; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for SZ in 16 32 64 128 256 512; do
    sips -z $((SZ * 2)) $((SZ * 2)) "$HIER/Resources/Emblem.png" \
      --out "$ICONSET/icon_${SZ}x${SZ}@2x.png" >/dev/null 2>&1 || true
    sips -z "$SZ" "$SZ" "$HIER/Resources/Emblem.png" \
      --out "$ICONSET/icon_${SZ}x${SZ}.png" >/dev/null 2>&1 || true
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null || true
  rm -rf "$(dirname "$ICONSET")"
  [ -f "$APP/Contents/Resources/AppIcon.icns" ] && echo "   AppIcon: ok"
fi

# Signatur: ad-hoc reicht fuer lokalen Start (kein Gatekeeper-Problem beim
# ersten Start aus dem Finder, solange die App nicht verschoben wird).
codesign --force --sign - "$APP" >/dev/null 2>&1 && echo "   Signatur: ad-hoc" || echo "   Signatur: uebersprungen"

echo "   Binary : $(lipo -archs "$BIN" 2>/dev/null || echo unbekannt)"
echo "   Groesse: $(du -sh "$APP" | cut -f1)"
echo "== fertig: $APP =="
