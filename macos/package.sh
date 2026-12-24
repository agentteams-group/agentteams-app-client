#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
: "${MACOS_SIGN_IDENTITY:?Set MACOS_SIGN_IDENTITY to the full Developer ID Application certificate name}"
: "${MACOS_NOTARY_PROFILE:?Set MACOS_NOTARY_PROFILE to a notarytool keychain profile}"
if [[ "$MACOS_SIGN_IDENTITY" != "Developer ID Application: "* ]] ||
   ! security find-identity -v -p codesigning | grep -F "\"$MACOS_SIGN_IDENTITY\"" >/dev/null; then
  echo "Valid Developer ID Application: signing identity not found" >&2
  exit 1
fi

out="$PWD/../output/macos"
mkdir -p "$out"
work=$(mktemp -d "$out/.release.XXXXXX")
trap 'rm -rf "$work"' EXIT
AGENTTEAMS_MACOS_OUTPUT="$work/build" ./build.sh
mkdir "$work/root"
app="$work/root/AgentTeams.app"
mv "$work/build/AgentTeams.app" "$app"
ln -s /Applications "$work/root/Applications"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
dmg="$work/AgentTeams-v$version-macos.dmg"

codesign --force --sign "$MACOS_SIGN_IDENTITY" --timestamp --options runtime \
  --entitlements Distribution.entitlements "$app"
# The leaf OID identifies an Apple-issued Developer ID Application certificate.
codesign --verify --strict -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
hdiutil create -volname AgentTeams -srcfolder "$work/root" -format UDZO "$dmg"
codesign --sign "$MACOS_SIGN_IDENTITY" --timestamp "$dmg"
hdiutil verify "$dmg"

xcrun notarytool submit "$dmg" --keychain-profile "$MACOS_NOTARY_PROFILE" \
  --wait --output-format plist > "$work/result.plist"
plutil -p "$work/result.plist"
[[ $(plutil -extract status raw "$work/result.plist") == Accepted ]]
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
spctl --assess --type execute --verbose=2 "$app"
mv "$dmg" "$out/"
shasum -a 256 "$out/${dmg##*/}"
