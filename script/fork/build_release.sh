#!/usr/bin/env bash
# Builds the personal fork's production .app under dist-fork/.
#
# Differences from script/build_and_run.sh, all deliberate:
#   - the real bundle id (com.robinebers.openusage), so the fork reads the installed app's settings,
#     Application Support and Keychain service;
#   - NO Sparkle feed keys in Info.plist, so the updater never starts and an upstream release can never
#     replace this build (see Sources/OpenUsage/App/UpdaterController.swift);
#   - no entitlements, so no get-task-allow in a build that holds the user's sign-ins;
#   - a Developer ID identity with the hardened runtime and a timestamp, so Keychain grants and
#     permission grants stay stable across rebuilds.
#
# It stages and signs only. Installing is a separate, explicit step: script/fork/install.sh.
#
# Usage: script/fork/build_release.sh
# Env:   CODESIGN_IDENTITY  exact identity name or hash (default: the first "Developer ID Application")
#        FORK_VERSION       CFBundleShortVersionString (default: <base tag>-fork.1)

set -euo pipefail

TARGET_NAME="OpenUsage"
APP_DISPLAY="OpenUsage"
BUNDLE_ID="com.robinebers.openusage"
MIN_SYSTEM_VERSION="15.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DIST_DIR="$ROOT_DIR/dist-fork"
APP_BUNDLE="$DIST_DIR/$APP_DISPLAY.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_HELPERS="$APP_CONTENTS/Helpers"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$TARGET_NAME"
CLI_BINARY="$APP_HELPERS/openusage"
INFO_PLIST="$APP_CONTENTS/Info.plist"

BASE_TAG="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null || echo v0.0.0)"
# CFBundleShortVersionString carries no leading "v", so the tag's is dropped.
APP_VERSION="${FORK_VERSION:-${BASE_TAG#v}-fork.1}"
APP_BUILD="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"

echo "==> swift build (release)"
swift build -c release
BUILD_DIR="$(swift build -c release --show-bin-path)"
BUILD_BINARY="$BUILD_DIR/$TARGET_NAME"
BUILD_CLI_BINARY="$BUILD_DIR/openusage-cli"
for binary in "$BUILD_BINARY" "$BUILD_CLI_BINARY"; do
  [ -x "$binary" ] || { echo "missing built binary: $binary" >&2; exit 1; }
done

echo "==> staging $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_HELPERS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
cp "$BUILD_CLI_BINARY" "$CLI_BINARY"
chmod +x "$APP_BINARY" "$CLI_BINARY"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$CLI_BINARY"

# SwiftPM stamps the linked SDK as the deployment target, which makes AppKit fall back to legacy
# controls. Restamp the SDK while keeping the deployment target. Same as the upstream dev build.
echo "==> stamping linked SDK 26.0 (minos stays $MIN_SYSTEM_VERSION)"
vtool -set-build-version macos "$MIN_SYSTEM_VERSION" 26.0 -replace -output "$APP_BINARY.tmp" "$APP_BINARY"
mv "$APP_BINARY.tmp" "$APP_BINARY"
chmod +x "$APP_BINARY"

shopt -s nullglob
for bundle in "$BUILD_DIR"/*.bundle; do
  cp -R "$bundle" "$APP_RESOURCES/$(basename "$bundle")"
done
shopt -u nullglob

cp "$ROOT_DIR/assets/AppIcon.prebuilt/Assets.car" "$APP_RESOURCES/Assets.car"
cp "$ROOT_DIR/assets/AppIcon.prebuilt/AppIcon.icns" "$APP_RESOURCES/AppIcon.icns"

# No SUFeedURL, SUPublicEDKey, SUEnableAutomaticChecks or SUScheduledCheckInterval: without a feed the
# updater never starts, so nothing can replace this build with an upstream one.
cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$TARGET_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_DISPLAY</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_DISPLAY</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSExceptionDomains</key>
    <dict>
      <key>ts.net</key>
      <dict>
        <key>NSIncludesSubdomains</key>
        <true/>
        <key>NSExceptionAllowsInsecureHTTPLoads</key>
        <true/>
      </dict>
    </dict>
  </dict>
</dict>
</plist>
PLIST

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$CODESIGN_IDENTITY" ]; then
  CODESIGN_IDENTITY="$(/usr/bin/security find-identity -p codesigning -v 2>/dev/null \
    | /usr/bin/awk -F\" '/Developer ID Application:/ { print $2; exit }')"
fi
if [ -z "$CODESIGN_IDENTITY" ]; then
  echo "error: no Developer ID identity found. Set CODESIGN_IDENTITY, or the build's Keychain grants" >&2
  echo "       will change on every rebuild and macOS will ask again for each stored sign-in." >&2
  exit 1
fi
echo "==> signing with: $CODESIGN_IDENTITY"

"$ROOT_DIR/script/embed_sparkle.sh" "$APP_BUNDLE" "$APP_BINARY" "$CODESIGN_IDENTITY" \
  "--options runtime --timestamp" "$ROOT_DIR/.build/artifacts"

/usr/bin/codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$CLI_BINARY" >/dev/null
/usr/bin/codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE" >/dev/null

echo "==> verifying"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
if /usr/libexec/PlistBuddy -c "Print :SUFeedURL" "$INFO_PLIST" >/dev/null 2>&1; then
  echo "error: the staged bundle declares an update feed; it must not" >&2
  exit 1
fi

echo "==> built $APP_BUNDLE"
echo "    version $APP_VERSION (build $APP_BUILD), bundle id $BUNDLE_ID, no update feed"
