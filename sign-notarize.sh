#!/bin/bash
# Build → sign with your Developer ID → notarize with Apple → staple.
# The result installs on any Mac with no "unidentified developer" warning.
#
# ONE-TIME SETUP (needs an Apple Developer account, $99/yr):
#   1. Create a "Developer ID Application" certificate (Xcode ▸ Settings ▸ Accounts,
#      or developer.apple.com ▸ Certificates). It lands in your login keychain.
#   2. Find its exact name:
#        security find-identity -v -p codesigning
#      Copy the line like: "Developer ID Application: Your Name (AB12CD34EF)"
#   3. Make an app-specific password at appleid.apple.com (Sign-In & Security).
#   4. Store notarization credentials once:
#        xcrun notarytool store-credentials "WT-Notary" \
#            --apple-id "you@example.com" --team-id "AB12CD34EF" --password "abcd-efgh-ijkl-mnop"
#
# RUN:
#   DEV_ID="Developer ID Application: Your Name (AB12CD34EF)" AC_PROFILE="WT-Notary" ./sign-notarize.sh
set -euo pipefail
cd "$(dirname "$0")"

: "${DEV_ID:?Set DEV_ID to your \"Developer ID Application: …\" identity (see setup above)}"
: "${AC_PROFILE:?Set AC_PROFILE to your notarytool keychain profile name (see setup above)}"

APP="Workie Talkie.app"
ZIP="WorkieTalkie.zip"

echo "▶ Building release bundle…"
./build.sh release

echo "▶ Signing with hardened runtime…"
codesign --force --deep --options runtime --timestamp \
    --entitlements entitlements.plist \
    --sign "$DEV_ID" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "▶ Zipping for submission…"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "▶ Submitting to Apple (a few minutes)…"
xcrun notarytool submit "$ZIP" --keychain-profile "$AC_PROFILE" --wait

echo "▶ Stapling the ticket onto the app…"
xcrun stapler staple "$APP"

echo "✅ Signed & notarized → $APP"
echo "   Distribute the .app (or zip it) — it opens cleanly on any Mac."
