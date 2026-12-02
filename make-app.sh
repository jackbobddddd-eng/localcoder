#!/bin/sh
# Build LocalCoder.app and LocalCoder.dmg from source.
# Needs only the Xcode command line tools (swiftc, iconutil, hdiutil).
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
cd "$HERE"

APP="build/LocalCoder.app"
DMG="build/LocalCoder.dmg"
STAGE="build/dmg"

say() { printf '  %s\n' "$*"; }

command -v swiftc >/dev/null || { echo "need swiftc: xcode-select --install" >&2; exit 1; }

say "cleaning"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

say "compiling"
swiftc -O -o "$APP/Contents/MacOS/LocalCoder" app/main.swift

say "bundling"
cp app/Info.plist "$APP/Contents/Info.plist"

# icon: draw it, then let macOS build the .icns
python3 app/make-icon.py "$APP/Contents/Resources/icon.png"
rm -rf /tmp/lc.iconset
mkdir -p /tmp/lc.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s "$APP/Contents/Resources/icon.png" \
       --out "/tmp/lc.iconset/icon_${s}x${s}.png" >/dev/null 2>&1
done
for s in 16 32 128 256; do
  d=$((s * 2))
  sips -z $d $d "$APP/Contents/Resources/icon.png" \
       --out "/tmp/lc.iconset/icon_${s}x${s}@2x.png" >/dev/null 2>&1
done
iconutil -c icns /tmp/lc.iconset -o "$APP/Contents/Resources/LocalCoder.icns"

say "signing (ad-hoc)"
codesign --force --deep --sign - "$APP" 2>/dev/null

say "making the dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/READ ME FIRST.txt" <<'TXT'
LocalCoder — an AI coding assistant that runs on your Mac.

TO INSTALL
  1. Drag LocalCoder onto the Applications folder in this window.
  2. Open Applications and double-click LocalCoder.
  3. The first time, macOS may say it cannot check the app for malware.
     That is because it is not signed with a paid Apple developer account.
     Right-click (or Control-click) LocalCoder, choose Open, then Open again.
     You only do this once.
  4. The app sets itself up. It asks to install Ollama, a free helper that
     runs the AI, then downloads the model (about 5 GB, once).
  5. Choose a folder and start asking questions.

Nothing is sent anywhere. The only thing the app talks to is Ollama on this
computer.
TXT

hdiutil create -volname "LocalCoder" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

say "done"
say "app: $HERE/$APP"
say "dmg: $HERE/$DMG  ($(du -h "$DMG" | cut -f1))"
