#!/usr/bin/env bash
# Build unsigned release candidates without installing or publishing them.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "${1:-all}" in
    watchOS|wearOS|all) platform="${1:-all}" ;;
    *) echo "Usage: $0 [watchOS|wearOS|all]" >&2; exit 2 ;;
esac
if [[ "$platform" != wearOS ]]; then
    cd "$root/watchOS"
    make check simulator
    # Device builds catch arm64_32 errors hidden by the 64-bit simulator.
    xcodebuild -project AgentTeamsWatch.xcodeproj -scheme AgentTeamsWatch \
        -configuration Release -destination 'generic/platform=watchOS' \
        -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
fi
if [[ "$platform" != watchOS ]]; then
    cd "$root/android"
    bash gradlew :core:test :wearOS:testDebugUnitTest :wearOS:assembleDebug \
        :wearOS:assembleRelease --console=plain
fi
