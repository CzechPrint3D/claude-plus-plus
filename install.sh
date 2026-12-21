#!/bin/sh
# Installs or updates Claude++ on macOS from the latest GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/CzechPrint3D/claude-plus-plus/main/install.sh | sh
#
# What it does: downloads Claude++-<version>.dmg from the latest release, checks its SHA-256 against the
# digest GitHub publishes for the file, checks the app inside (bundle id, version, signature), quits the
# Claude++ it replaces, swaps the app, and starts it again. Profiles and settings are kept (they live in
# ~/Library/Application Support/Claude++). Claude Desktop itself and its running profiles are not touched.
#
# Options: --dir <folder>   install into this folder (default: where Claude++ is now, else /Applications)
#          --no-launch      do not start Claude++ afterwards
#          --reinstall      install even when the same version is already there
set -eu

# Everything is in one function called on the last line: when the download of this script is cut off, nothing runs.
main() {

REPO="CzechPrint3D/claude-plus-plus"
BUNDLE_ID="local.ClaudePlusPlus"
DIR=""
LAUNCH=1
REINSTALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dir)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "--dir needs a folder" >&2; exit 2; }
      DIR="$2"; shift 2 ;;
    --no-launch) LAUNCH=0; shift ;;
    --reinstall) REINSTALL=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "Claude++ runs on macOS only."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 14 ] || fail "Claude++ needs macOS 14 or newer (this Mac has $(sw_vers -productVersion))."

TMP=$(mktemp -d)
MNT="$TMP/mnt"
cleanup() { hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT INT TERM

say "Checking the latest Claude++ release on GitHub..."
curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: claude-plus-plus-installer" \
  "https://api.github.com/repos/$REPO/releases/latest" -o "$TMP/release.json" || fail "Could not reach GitHub."

# JSON is read with JavaScript for Automation, which every Mac has (no Python or jq needed).
info=$(osascript -l JavaScript - "$TMP/release.json" <<'JS'
function run(argv) {
  const r = JSON.parse($.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js);
  const v = String(r.tag_name || "").replace(/^v/, "");
  const a = (r.assets || []).find(x => x.name === "Claude++-" + v + ".dmg");
  if (!/^[0-9]+(\.[0-9]+){0,3}$/.test(v) || !a || r.draft || r.prerelease) return "";
  return [v, a.browser_download_url, String(a.digest || "").replace(/^sha256:/, ""), a.size].join("\n");
}
JS
) || fail "Could not read the release information."
VERSION=$(printf '%s\n' "$info" | sed -n 1p)
URL=$(printf '%s\n' "$info" | sed -n 2p)
SHA=$(printf '%s\n' "$info" | sed -n 3p)
[ -n "$VERSION" ] || fail "The latest release has no Claude++ DMG."
case "$URL" in "https://github.com/$REPO/releases/download/"*) ;; *) fail "Unexpected download address: $URL" ;; esac
printf '%s' "$SHA" | grep -Eq '^[0-9a-f]{64}$' || fail "GitHub gives no SHA-256 for the DMG."

# where to install: --dir, else the folder of the Claude++ that exists now, else /Applications
if [ -n "$DIR" ]; then
  case "$DIR" in /*) ;; *) fail "--dir needs a full path (starting with /), not $DIR." ;; esac
  case "$DIR" in
    *.app|*.app/*|*/../*|*/..|/Volumes/*|/System/*|/Library/*|/usr/*|/bin/*|/sbin/*)
      fail "--dir $DIR is not a place for apps. Use /Applications or \$HOME/Applications." ;;
  esac
  TARGET="${DIR%/}/Claude++.app"
elif [ -d "/Applications/Claude++.app" ]; then
  TARGET="/Applications/Claude++.app"
elif [ -d "$HOME/Applications/Claude++.app" ]; then
  TARGET="$HOME/Applications/Claude++.app"
elif [ -w /Applications ]; then
  TARGET="/Applications/Claude++.app"
else
  mkdir -p "$HOME/Applications"
  TARGET="$HOME/Applications/Claude++.app"
fi
PARENT=$(dirname "$TARGET")
mkdir -p "$PARENT"
[ -w "$PARENT" ] || fail "Cannot write to $PARENT. Run again with --dir \"\$HOME/Applications\"."

if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
  [ -d "$TARGET" ] && [ ! -L "$TARGET" ] || fail "$TARGET exists and is not an app. Nothing was changed."
  [ "$(defaults read "$TARGET/Contents/Info" CFBundleIdentifier 2>/dev/null)" = "$BUNDLE_ID" ] \
    || fail "$TARGET is not Claude++. Nothing was changed."
  OLD=$(defaults read "$TARGET/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "?")
  if [ "$OLD" = "$VERSION" ] && [ "$REINSTALL" = 0 ]; then
    say "Claude++ $VERSION in $PARENT is up to date. Nothing to do (use --reinstall to install it again)."
    exit 0
  fi
  say "Updating Claude++ $OLD in $PARENT to $VERSION."
else
  OLD=""
  say "Installing Claude++ $VERSION into $PARENT."
fi

say "Downloading Claude++-$VERSION.dmg..."
curl -fsSL -o "$TMP/Claude++.dmg" "$URL" || fail "Download failed."
GOT=$(shasum -a 256 "$TMP/Claude++.dmg" | cut -d' ' -f1)
[ "$GOT" = "$SHA" ] || fail "SHA-256 does not match GitHub ($GOT). Nothing was installed."
say "SHA-256 matches GitHub."

mkdir -p "$MNT"
hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MNT" "$TMP/Claude++.dmg" >/dev/null 2>&1 || fail "Could not open the DMG."
APP="$MNT/Claude++.app"
[ "$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null)" = "$BUNDLE_ID" ] || fail "The DMG does not contain Claude++."
[ "$(defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null)" = "$VERSION" ] || fail "The DMG contains a different version."
codesign --verify --strict "$APP" 2>/dev/null || fail "The app's signature is broken."

NEW="$PARENT/.Claude++-$VERSION.new.app"
rm -rf "$NEW"
ditto "$APP" "$NEW"

# quit only the Claude++ that runs from the place being replaced (Claude itself keeps running)
EXE="$TARGET/Contents/MacOS/ClaudePlusPlus"
pids() { ps -axo pid=,comm= | awk -v p="$EXE" '{ pid = $1; sub(/^ *[0-9]+ /, ""); if ($0 == p) print pid }'; }
if [ -n "$(pids)" ]; then
  say "Quitting the running Claude++ (Claude and its profiles keep running)..."
  # its notification-click watcher (log stream); versions 1.3.1 and 1.3.2 would leave it running after a kill
  helpers=$(for p in $(pids); do ps -axo pid=,ppid=,command= | awk -v pp="$p" '$2 == pp && $3 == "/usr/bin/log" && $4 == "stream" { print $1 }'; done)
  kill $(pids) 2>/dev/null || true
  [ -n "$helpers" ] && kill $helpers 2>/dev/null || true
  i=0; while [ -n "$(pids)" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done
  [ -z "$(pids)" ] || fail "Claude++ did not quit. Quit it from its menu and run this again."
fi

if [ -d "$TARGET" ]; then
  mv "$TARGET" "$TMP/old.app"
  if ! mv "$NEW" "$TARGET"; then mv "$TMP/old.app" "$TARGET"; fail "Could not replace the app."; fi
else
  mv "$NEW" "$TARGET"
fi
# a new modification date makes the Dock and Finder show the new icon (they cache icons of apps kept in the Dock)
touch "$TARGET"
say "Installed Claude++ $VERSION to $TARGET."

if [ "$LAUNCH" = 1 ]; then
  # a clean environment, as if started from the Finder (no variables of the terminal or of an agent session)
  env -i HOME="$HOME" USER="${USER:-$(id -un)}" /usr/bin/open "$TARGET"
  say "Claude++ is running: look for its icon in the menu bar."
fi
[ -n "$OLD" ] && say "Your profiles and settings were kept."
# 1.3.0 and newer offer their own updates
case "$VERSION" in
  0.*|1.[0-2]|1.[0-2].*) ;;
  *) say "From now on Claude++ offers its own updates (a card in its menu)." ;;
esac
exit 0
}

main "$@"
