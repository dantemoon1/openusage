#!/usr/bin/env bash
# Copies the installed OpenUsage app and its non-secret configuration somewhere restorable.
#
# It never reads, copies or exports Keychain items: sign-ins stay exactly where they are, and
# script/fork/rollback.sh leaves them alone too.
#
# Usage: script/fork/backup_existing.sh [destination]
#        default destination: ~/Developer/openusage-backups/<UTC timestamp>

set -euo pipefail

DEST="${1:-$HOME/Developer/openusage-backups/$(date -u +%Y%m%dT%H%M%SZ)}"
APP="/Applications/OpenUsage.app"
PREFS="$HOME/Library/Preferences/com.robinebers.openusage.plist"
TELEMETRY="$HOME/Library/Preferences/com.robinebers.openusage.telemetry.plist"

[ -d "$APP" ] || { echo "error: $APP not found" >&2; exit 1; }
mkdir -p "$DEST"

echo "==> backing up to $DEST"
ditto "$APP" "$DEST/OpenUsage.app"
for plist in "$PREFS" "$TELEMETRY"; do
  [ -f "$plist" ] && cp -p "$plist" "$DEST/$(basename "$plist")"
done
for directory in \
  "$HOME/Library/Application Support/OpenUsage" \
  "$HOME/Library/Application Support/com.robinebers.openusage" \
  "$HOME/Library/HTTPStorages/com.robinebers.openusage" \
  "$HOME/Library/Caches/com.robinebers.openusage"; do
  if [ -d "$directory" ]; then
    mkdir -p "$DEST/Library/$(dirname "${directory#"$HOME/Library/"}")"
    ditto "$directory" "$DEST/Library/${directory#"$HOME/Library/"}"
  fi
done

{
  echo "backup taken: $(date -u +%FT%TZ)"
  echo "app: $APP"
  echo "bundle id: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
  echo "version: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
  echo "build: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
  echo "signature:"
  /usr/bin/codesign -dv "$APP" 2>&1 | grep -E '^(Authority|TeamIdentifier|Identifier)=' | sed 's/^/  /'
  echo "update feed: $(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" 2>/dev/null || echo none)"
  echo "keychain items: NOT copied, NOT read, NOT exported"
  echo "restore: script/fork/rollback.sh $DEST"
} >"$DEST/MANIFEST.txt"

echo "==> done"
cat "$DEST/MANIFEST.txt"
