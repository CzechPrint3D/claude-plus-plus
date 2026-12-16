#!/bin/zsh
# Sestaví Claude++.app (univerzální: Apple Silicon i Intel).
#   ./build.sh               sestaví a nainstaluje do ~/Applications a spustí
#   ./build.sh --no-launch   sestaví a nainstaluje, nespustí
#   ./build.sh --dist        vytvoří instalační DMG, návod a novinky do ../Pro kolegy/
# Mezivýsledky vznikají v dočasné složce, která se na konci smaže.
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
  echo "• Kompiluji ($ARCH)…"
  xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" -module-cache-path "$TMP/modules-$ARCH" \
    -parse-as-library -module-name ClaudePlusPlus Sources/App/*.swift -o "$TMP/ClaudePlusPlus-$ARCH"
done
lipo -create "$TMP/ClaudePlusPlus-arm64" "$TMP/ClaudePlusPlus-x86_64" -output "$APP/Contents/MacOS/ClaudePlusPlus"

cp Info.plist "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"

echo "• Kreslím ikonu…"
"$APP/Contents/MacOS/ClaudePlusPlus" --render-app-icon "$APP/Contents/Resources/AppIcon.icns"

echo "• Podepisuji (ad-hoc)…"
# hardened runtime: jiné programy nemohou do Claude++ vložit kód a zneužít jeho oprávnění
codesign --force --options runtime --entitlements ClaudePlusPlus.entitlements --sign - "$APP"
codesign --verify --strict "$APP"

if [[ "$MODE" == "--dist" ]]; then
  echo "• Vytvářím instalační DMG…"
  OUTDIR="../Pro kolegy"
  STAGE="$TMP/dmg"
  mkdir -p "$STAGE" "$OUTDIR"
  ditto "$APP" "$STAGE/$APP_NAME.app"
  ln -s /Applications "$STAGE/Aplikace"
  OUT="$OUTDIR/$APP_NAME $VERSION.dmg"
  # starší Mac verze se přesunou do archiv/, nemažou se (Windows balíčky zůstávají)
  for OLD in "$OUTDIR"/"$APP_NAME "*.dmg(N) "$OUTDIR"/"$APP_NAME "*.zip(N); do
    [[ "$OLD" == *"pro Windows"* ]] && continue
    OLDVER=$(basename "$OLD" | sed -E 's/^Claude\+\+ ([0-9]+(\.[0-9]+)*).*/\1/')
    [[ "$OLDVER" == "$VERSION" ]] && { rm -f "$OLD"; continue; }
    mkdir -p "archiv/$APP_NAME $OLDVER pro kolegy"
    mv "$OLD" "archiv/$APP_NAME $OLDVER pro kolegy/"
  done
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -quiet "$OUT"
  # české interní dokumenty nejsou ve veřejném repozitáři; bez nich se použije anglické README a CHANGELOG
  [[ -f Instalace.md ]] && cp Instalace.md "$OUTDIR/Jak nainstalovat.txt" || cp README.md "$OUTDIR/Jak nainstalovat.txt"
  [[ -f Novinky.md ]] && cp Novinky.md "$OUTDIR/Co je nového.txt" || cp CHANGELOG.md "$OUTDIR/Co je nového.txt"
  # čistý zip ke sdílení (Slack, e-mail): složka „Claude++“ s DMG a návodem, bez .DS_Store a rozšířených atributů
  ZIPSTAGE="$TMP/zip/$APP_NAME"
  mkdir -p "$ZIPSTAGE"
  cp "$OUT" "$OUTDIR/Jak nainstalovat.txt" "$OUTDIR/Co je nového.txt" "$ZIPSTAGE/"
  ditto -c -k --norsrc --noextattr --keepParent "$ZIPSTAGE" "$OUTDIR/$APP_NAME $VERSION.zip"
  # zip se zdrojovým kódem (bez archivu a mezivýsledků)
  SRCSTAGE="$TMP/src/$APP_NAME-$VERSION-zdroj"
  mkdir -p "$SRCSTAGE"
  for F in README.md CHANGELOG.md SECURITY.md LICENSE build.sh Info.plist ClaudePlusPlus.entitlements Instalace.md Novinky.md AUDIT.md Sources docs tools; do
    [[ -e "$F" ]] && cp -R "$F" "$SRCSTAGE/"
  done
  find "$SRCSTAGE" -name '.DS_Store' -delete
  ditto -c -k --norsrc --noextattr --keepParent "$SRCSTAGE" "$OUTDIR/$APP_NAME $VERSION – zdrojový kód.zip"
  echo "Hotovo: $OUT, $OUTDIR/$APP_NAME $VERSION.zip, $OUTDIR/$APP_NAME $VERSION – zdrojový kód.zip"
  exit 0
fi

DEST_DIR="$HOME/Applications"
DEST="$DEST_DIR/$APP_NAME.app"
echo "• Instaluji do $DEST…"
mkdir -p "$DEST_DIR"
# nová verze se nejdřív celá zkopíruje vedle, teprve pak se vymění (při chybě zůstane stará)
NEW="$DEST_DIR/.$APP_NAME.new.app"
rm -rf "$NEW"
ditto "$APP" "$NEW"
if pgrep -x ClaudePlusPlus >/dev/null; then
  pkill -x ClaudePlusPlus || true
  for _ in {1..50}; do pgrep -x ClaudePlusPlus >/dev/null || break; sleep 0.1; done
fi
if [[ -e "$DEST" ]]; then mv "$DEST" "$TMP/old.app"; fi
mv "$NEW" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"

if [[ "$MODE" != "--no-launch" ]]; then
  # spustit s čistým prostředím (jako z Finderu), ne s proměnnými terminálu nebo relace
  env -i HOME="$HOME" USER="$USER" /usr/bin/open "$DEST"
fi
echo "Hotovo: $DEST"
