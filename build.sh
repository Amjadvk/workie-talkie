#!/bin/bash
# Build Workie Talkie and assemble a runnable .app bundle.
#   ./build.sh            release build (default)
#   ./build.sh debug      faster debug build
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP="Workie Talkie.app"

# The marketing version lives in one file, ./VERSION, so a plain ./build.sh always
# stamps the right number. It used to default to whatever Info.plist happened to say
# (0.1.0), which meant forgetting APP_VERSION= shipped a build labelled with an old
# version. Bump ./VERSION for a release; override with APP_VERSION= for a one-off.
APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < VERSION 2>/dev/null)}"
if [[ -z "$APP_VERSION" ]]; then
    echo "✗ No version. Put one in ./VERSION (e.g. 0.1.8) or pass APP_VERSION=." >&2
    exit 1
fi
# A timestamp, so the build number always increases without anyone tracking it.
# This is the number Sparkle compares to decide an update exists; it only has to
# go up, and it is not shown to users.
APP_BUILD="${APP_BUILD:-$(date +%y%m%d%H%M)}"

# QStore's appcast and public signing key, for in-app updates.
SU_FEED_URL="${SU_FEED_URL:-https://qstore.pages.dev/apps/workie-talkie/appcast.xml}"
SU_PUBLIC_KEY="${SU_PUBLIC_KEY:-M0oJuHc4OHLR+GvxbI8oOsFmXaA2+gJBgJ6knI2cXzU=}"

echo "▶ Compiling ($CONFIG)…"
swift build -c "$CONFIG"

BIN="$(swift build -c "$CONFIG" --show-bin-path)/WorkieTalkie"

echo "▶ Generating artwork…"
ICONS=".build/icons"
mkdir -p "$ICONS"
swift Tools/GenerateIcon.swift "$ICONS"

echo "▶ Embedding Sparkle.framework…"
SPARKLE_FRAMEWORK="$(find .build -maxdepth 4 -name 'Sparkle.framework' -type d | head -n 1)"

echo "▶ Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/WorkieTalkie"
cp Info.plist "$APP/Contents/Info.plist"

if [[ -n "$SPARKLE_FRAMEWORK" ]]; then
    mkdir -p "$APP/Contents/Frameworks"
    ditto "$SPARKLE_FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"
    echo "   • Sparkle from $SPARKLE_FRAMEWORK"
else
    echo "   ! Sparkle.framework not found — in-app updates will not work" >&2
fi

# Stamp version and Sparkle settings into the copied plist, leaving the source
# Info.plist untouched.
plist="$APP/Contents/Info.plist"
set_key() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$plist" 2>/dev/null \
              || /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$plist"; }
[[ -n "$APP_VERSION" ]] && set_key CFBundleShortVersionString "$APP_VERSION"
[[ -n "$APP_BUILD"   ]] && set_key CFBundleVersion "$APP_BUILD"
set_key SUFeedURL "$SU_FEED_URL"
set_key SUPublicEDKey "$SU_PUBLIC_KEY"
/usr/libexec/PlistBuddy -c "Add :SUEnableAutomaticChecks bool true" "$plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :SUEnableAutomaticChecks true" "$plist"
echo "   • version $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist") \
(build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist"))"

# Sparkle decides "is there an update?" from CFBundleVersion, which is the timestamp
# above and so always increases. CFBundleShortVersionString is only what people read.
if [[ -f .last-build-version ]] && [[ "$(cat .last-build-version)" == "$APP_VERSION" ]]; then
    echo "   ! $APP_VERSION was already built. Bump ./VERSION before pushing to QStore."
fi
echo "$APP_VERSION" > .last-build-version

iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONS/AppIcon.iconset"
cp "$ICONS/MenuBarIcon.png" "$APP/Contents/Resources/MenuBarIcon.png"

# Bundle any custom sound files (chirp.* / roger.*) placed in Sounds/.
shopt -s nullglob
for f in Sounds/*.wav Sounds/*.mp3 Sounds/*.m4a Sounds/*.caf Sounds/*.aiff Sounds/*.aif; do
    echo "   • bundling sound: $f"
    cp "$f" "$APP/Contents/Resources/"
done
shopt -u nullglob

# Which identity to sign with.
#
# This decides whether macOS thinks each build is the SAME app as the last one.
# Permissions (microphone, calendar) are stored against the signature's "designated
# requirement". Ad-hoc signing has no certificate, so that requirement is the hash of
# the binary itself — which changes with every build, making every update look like a
# brand-new app and re-asking for every permission. Signing with a certificate makes
# the requirement name the certificate instead, which does not change, so permissions
# survive updates.
#
# Override with SIGN_IDENTITY=... ./build.sh, or SIGN_IDENTITY=- to force ad-hoc.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1)"
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1)"
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="-"
    echo "   ! No signing certificate found — falling back to ad-hoc."
    echo "     Every update will ask for microphone and calendar access again."
fi

if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "▶ Ad-hoc code signing (needed for mic + local network permissions)…"
else
    echo "▶ Code signing as ${SIGN_IDENTITY}…"
fi
if [[ -d "$APP/Contents/Frameworks/Sparkle.framework" ]]; then
    # Sparkle ships a helper app and an XPC service that each need their own
    # signature; --deep does not reliably re-sign those.
    find "$APP/Contents/Frameworks/Sparkle.framework" \
         \( -name '*.app' -o -name '*.xpc' \) -print0 2>/dev/null |
      while IFS= read -r -d '' nested; do
        codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$nested" >/dev/null 2>&1 || true
      done
    codesign --force --sign "$SIGN_IDENTITY" --timestamp=none \
      "$APP/Contents/Frameworks/Sparkle.framework" >/dev/null 2>&1 || true
fi
# No --options runtime here: hardened runtime enables library validation, which
# requires embedded frameworks to share the app's Team ID. Ad-hoc signatures have
# none, so Sparkle.framework would be rejected and the app would die at launch.
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"

# Say plainly whether this build will keep its permissions. A cdhash requirement is
# the tell-tale of ad-hoc signing and means they will be asked for again.
if codesign -d -r- "$APP" 2>&1 | grep -q 'designated => cdhash'; then
    echo "   ! Identity is the binary hash, so this build counts as a new app:"
    echo "     microphone and calendar access will be requested again."
else
    echo "   • Stable signing identity — permissions carry over between updates."
fi

echo "✅ Done → $APP"
echo "   Launch it with:  open \"$APP\""
