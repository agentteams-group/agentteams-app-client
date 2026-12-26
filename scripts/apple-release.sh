#!/usr/bin/env bash
# Local by default. Only "upload" sends a build to App Store Connect.
set -euo pipefail
cd "$(dirname "$0")/.."
platform=${1:-}
action=${2:-check}
case "$platform" in
    ios)
        project=ios/AgentTeamsMobile.xcodeproj
        scheme=AgentTeamsMobile
        id=${IOS_ID:-org.agentteams.mobile}
        settings=("PRODUCT_BUNDLE_IDENTIFIER=$id")
        ;;
    watch)
        project=watchOS/AgentTeamsWatch.xcodeproj
        scheme=AgentTeamsWatchStore
        id=${WATCH_ROOT_ID:-org.agentteams.watch}
        settings=("WATCH_ROOT_ID=$id")
        case "${PUSH:-0}" in
            1) settings+=(WATCH_ENTITLEMENTS=Push.production.entitlements WATCH_FEATURES=WATCH_PUSH) ;;
            0) ;;
            *) echo "PUSH must be 0 or 1" >&2; exit 2 ;;
        esac
        ;;
    *) echo "Usage: bash scripts/apple-release.sh ios|watch [check|export|upload]" >&2; exit 2 ;;
esac
case "$action" in
    check) settings+=(CODE_SIGNING_ALLOWED=NO) ;;
    export|upload)
        : "${TEAM_ID:?Set TEAM_ID to your Apple Developer team}"
        settings+=("DEVELOPMENT_TEAM=$TEAM_ID" -allowProvisioningUpdates)
        ;;
    *) echo "Invalid action: $action" >&2; exit 2 ;;
esac
if [[ -n ${BUILD_NUMBER:-} ]]; then
    [[ $BUILD_NUMBER =~ ^[1-9][0-9]*$ ]] || { echo "Invalid BUILD_NUMBER" >&2; exit 2; }
    settings+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
fi
out="$PWD/output/apple/$platform"
mkdir -p "$out"
run=$(mktemp -d "$out/$action.XXXXXX")
archive="$run/$scheme.xcarchive"
xcodebuild archive -project "$project" -scheme "$scheme" -configuration Release \
    -destination generic/platform=iOS -derivedDataPath "$out/DerivedData" \
    -archivePath "$archive" "${settings[@]}"
python3 scripts/check-apple-archive.py "$archive" "$platform" "$id"
if [[ $action == check ]]; then exit 0; fi

options="$run/ExportOptions.plist"
plutil -create xml1 "$options"
plutil -insert method -string app-store-connect "$options"
plutil -insert destination -string "$action" "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert teamID -string "$TEAM_ID" "$options"
plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$run/distribution" \
    -exportOptionsPlist "$options" -allowProvisioningUpdates
