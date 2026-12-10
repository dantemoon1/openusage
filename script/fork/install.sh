#!/usr/bin/env bash
# Replaces the installed OpenUsage with the fork's staged build. It refuses to run without --yes, and
# it refuses to run at all unless a backup exists and the installed app is not running.
#
# Usage: script/fork/install.sh --yes [--backup <dir>]

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGED="$ROOT_DIR/dist-fork/OpenUsage.app"
INSTALLED="/Applications/OpenUsage.app"
CONFIRMED=false
BACKUP=""

while [ $# -gt 0 ]; do
  case "$1" in
    --yes) CONFIRMED=true ;;
    --backup) BACKUP="${2:-}"; shift ;;
    *) echo "usage: $0 --yes [--backup <dir>]" >&2; exit 2 ;;
  esac
  shift
done

[ -d "$STAGED" ] || { echo "error: $STAGED not found; run script/fork/build_release.sh first" >&2; exit 1; }
[ -d "$INSTALLED" ] || { echo "error: $INSTALLED not found; nothing to replace" >&2; exit 1; }
"$CONFIRMED" || { echo "refusing to replace $INSTALLED without --yes" >&2; exit 2; }

if [ -z "$BACKUP" ]; then
  BACKUP="$(ls -dt "$HOME"/Developer/openusage-backups/*/ 2>/dev/null | head -n1 || true)"
fi
[ -n "$BACKUP" ] && [ -d "$BACKUP/OpenUsage.app" ] || {
  echo "error: no backup found; run script/fork/backup_existing.sh first" >&2; exit 1
}
echo "==> rollback point: $BACKUP"

if pgrep -f "^$INSTALLED/Contents/MacOS/OpenUsage" >/dev/null 2>&1; then
  echo "==> quitting the installed OpenUsage"
  osascript -e 'tell application id "com.robinebers.openusage" to quit' 2>/dev/null || true
  for _ in $(seq 1 40); do
    pgrep -f "^$INSTALLED/Contents/MacOS/OpenUsage" >/dev/null 2>&1 || break
    sleep 0.25
  done
  pgrep -f "^$INSTALLED/Contents/MacOS/OpenUsage" >/dev/null 2>&1 && {
    echo "error: the installed app is still running; quit it and try again" >&2; exit 1
  }
fi

echo "==> installing $STAGED -> $INSTALLED"
rm -rf "$INSTALLED"
ditto "$STAGED" "$INSTALLED"

echo "==> verifying"
/usr/bin/codesign --verify --deep --strict "$INSTALLED"
echo "    version $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED/Contents/Info.plist")"
echo "    bundle id $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INSTALLED/Contents/Info.plist")"
if /usr/libexec/PlistBuddy -c "Print :SUFeedURL" "$INSTALLED/Contents/Info.plist" >/dev/null 2>&1; then
  echo "error: the installed build declares an update feed" >&2; exit 1
fi

cat <<'NOTES'

==> installed. Read this before launching:

  * macOS may ask for each stored sign-in once: "OpenUsage wants to use your confidential
    information stored in com.robinebers.openusage.accounts". Choose "Always Allow" to keep it.
    Nothing about the Keychain is changed by OpenUsage itself.
  * An account whose sign-in cannot be read says so on its page. Reconnect it there; it is never
    silently reset.
  * An Antigravity account from the removed sign-in flow asks to be reconnected to the Antigravity CLI.
    Reconnecting replaces that account's stored item, which holds the old, unused Google sign-in.
  * The fork ships no update feed, so nothing replaces it automatically.

  Roll back with: script/fork/rollback.sh <backup dir>
NOTES
