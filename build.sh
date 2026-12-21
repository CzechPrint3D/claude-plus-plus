#!/bin/zsh
# Builds Claude++.app (universal: Apple silicon and Intel).
#   ./build.sh               build, install to ~/Applications and launch
#   ./build.sh --no-launch   build and install, do not launch
#   ./build.sh --dist        build the release DMG Claude++-<version>.dmg into ./dist (or $CLAUDEPP_DIST)
# Intermediate files live in a temporary folder that is removed at the end.
set -euo pipefail

cd "${0:A:h}"
APP_NAME="Claude++"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
MODE="${1:-}"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  echo "• Compiling ($ARCH)…"
  xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" -module-cache-path "$TMP/modules-$ARCH" \
    -parse-as-library -module-name ClaudePlusPlus Sources/App/*.swift -o "$TMP/ClaudePlusPlus-$ARCH"
done
lipo -create "$TMP/ClaudePlusPlus-arm64" "$TMP/ClaudePlusPlus-x86_64" -output "$APP/Contents/MacOS/ClaudePlusPlus"
# names of internal functions are only needed to read crash reports: they take almost half of the program
cp "$APP/Contents/MacOS/ClaudePlusPlus" "$TMP/ClaudePlusPlus.symbols"
strip -x "$APP/Contents/MacOS/ClaudePlusPlus"

cp Info.plist "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
# translations (English is the base language in the code)
for L in Resources/*.lproj(N); do ditto "$L" "$APP/Contents/Resources/${L:t}"; done
for S in "$APP"/Contents/Resources/*.lproj/*.strings(N); do plutil -lint -s "$S"; done

echo "• Drawing the icon…"
"$APP/Contents/MacOS/ClaudePlusPlus" --render-app-icon "$APP/Contents/Resources/AppIcon.icns"

echo "• Signing (ad hoc, hardened runtime)…"
# hardened runtime: other programs cannot load code into Claude++ and use its permissions
codesign --force --options runtime --entitlements ClaudePlusPlus.entitlements --sign - "$APP"
codesign --verify --strict "$APP"

if [[ "$MODE" == "--dist" ]]; then
  OUTDIR="${CLAUDEPP_DIST:-dist}"
  STAGE="$TMP/dmg"
  mkdir -p "$STAGE" "$OUTDIR"
  ditto "$APP" "$STAGE/$APP_NAME.app"
  ln -s /Applications "$STAGE/Applications"
  OUT="$OUTDIR/$APP_NAME-$VERSION.dmg"
  rm -f "$OUT"
  echo "• Creating $OUT…"
  # LZMA compression, readable by every macOS Claude++ runs on (10.15 and newer)
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format ULMO -quiet "$OUT"
  # for reading crash reports of this build (atos -o); not part of the release
  gzip -9 -c "$TMP/ClaudePlusPlus.symbols" > "$OUTDIR/$APP_NAME-$VERSION.symbols.gz"
  shasum -a 256 "$OUT"
  echo "Done: $OUT"
  exit 0
fi

DEST_DIR="$HOME/Applications"
DEST="$DEST_DIR/$APP_NAME.app"
echo "• Installing to $DEST…"
mkdir -p "$DEST_DIR"
# copy the new version next to the old one first and swap afterwards (on failure the old one stays)
NEW="$DEST_DIR/.$APP_NAME.new.app"
rm -rf "$NEW"
ditto "$APP" "$NEW"
if pgrep -x ClaudePlusPlus >/dev/null; then
  # its notification-click watcher (log stream) too; older builds would leave it running after a kill
  for p in $(pgrep -x ClaudePlusPlus); do
    ps -axo pid=,ppid=,command= | awk -v pp="$p" '$2 == pp && $3 == "/usr/bin/log" && $4 == "stream" { print $1 }' | xargs kill 2>/dev/null || true
  done
  pkill -x ClaudePlusPlus || true
  for _ in {1..50}; do pgrep -x ClaudePlusPlus >/dev/null || break; sleep 0.1; done
fi
if [[ -e "$DEST" ]]; then mv "$DEST" "$TMP/old.app"; fi
mv "$NEW" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"

if [[ "$MODE" != "--no-launch" ]]; then
  # a clean environment, as if started from the Finder (no variables of the terminal or of a session)
  env -i HOME="$HOME" USER="$USER" /usr/bin/open "$DEST"
fi
echo "Done: $DEST"
