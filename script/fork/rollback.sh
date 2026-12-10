#!/usr/bin/env bash
# Puts the backed-up app and its non-secret configuration back. Keychain items are left untouched.
#
# Usage: script/fork/rollback.sh <backup dir> [--yes]

set -euo pipefail

BACKUP="${1:-}"
CONFIRMED="${2:-}"
[ -n "$BACKUP" ] && [ -d "$BACKUP/OpenUsage.app" ] || {
  echo "usage: $0 <backup dir> [--yes]" >&2; exit 2
}
[ "$CONFIRMED" = "--yes" ] || { echo "refusing to restore without --yes" >&2; exit 2; }

INSTALLED="/Applications/OpenUsage.app"
PREFS="$HOME/Library/Preferences/com.robinebers.openusage.plist"

if pgrep -f "^$INSTALLED/Contents/MacOS/OpenUsage" >/dev/null 2>&1; then
  osascript -e 'tell application id "com.robinebers.openusage" to quit' 2>/dev/null || true
  sleep 1
fi

echo "==> restoring $BACKUP/OpenUsage.app -> $INSTALLED"
rm -rf "$INSTALLED"
ditto "$BACKUP/OpenUsage.app" "$INSTALLED"

# The fork is newer than a 0.8.1-beta build and writes settings keys that build does not know, so the
# saved preferences are restored too. Nothing is deleted: the current file is kept beside them.
if [ -f "$BACKUP/com.robinebers.openusage.plist" ]; then
  [ -f "$PREFS" ] && cp -p "$PREFS" "$PREFS.before-rollback"
  cp -p "$BACKUP/com.robinebers.openusage.plist" "$PREFS"
  echo "==> restored preferences (the previous file is kept as $PREFS.before-rollback)"
fi

echo "==> done: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED/Contents/Info.plist")"
echo "    Keychain items were not touched."
