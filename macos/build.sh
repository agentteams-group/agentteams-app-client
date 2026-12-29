#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/../output/macos"
app="$out/AgentTeams.app"
sdk="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
# Command Line Tools 27 ships SwiftUI interfaces without the State macro plugin.
if [[ "$sdk" == */CommandLineTools/* && -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk ]]; then
  sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
fi
flags=(-sdk "$sdk" -target "$(uname -m)-apple-macosx14.0" -swift-version 5 -parse-as-library -j 4)
mkdir -p "$out"
if [[ ! -f "$out/libATCore.a" || build.sh -nt "$out/libATCore.a" || -n "$(find ../ios/Sources/ATCore -name '*.swift' -newer "$out/libATCore.a" -print -quit)" ]]; then
  swiftc "${flags[@]}" -package-name AgentTeams -module-name ATCore -emit-module -emit-module-path "$out/ATCore.swiftmodule" -emit-library -static ../ios/Sources/ATCore/*.swift -o "$out/libATCore.a"
fi
swift build --package-path ../ios --scratch-path "$out/packages" --disable-automatic-resolution --target ZIPFoundation
zip="$out/packages/debug"
flags+=(-package-name AgentTeams -I "$out" -L "$out" -lATCore -I "$zip" -I "$zip/Modules"
  ../ios/Sources/ATUI/PresentationPreview.swift ../ios/Sources/ATUI/MessageCache.swift ../ios/Sources/ATUI/MessageMentions.swift ../ios/Sources/ATUI/ManagerInputs.swift ../ios/Sources/ATUI/DeviceLoginCard.swift ../ios/Sources/ATUI/ContextMeter.swift ../ios/Sources/ATUI/ChatWebPreview.swift)
flags+=(../ios/Sources/ATUI/AssistantReminderCard.swift ../ios/Sources/ATUI/SubagentDisclosure.swift ../ios/Sources/ATUI/JumpHighlight.swift ../ios/Sources/ATUI/AvatarEditor.swift ../ios/Sources/ATUI/AssistantMotionView.swift)
flags+=(../ios/Sources/ATUI/ReportingTimezoneView.swift)
flags+=(../ios/Sources/ATUI/InlineAudio.swift)
if [[ -f "$zip/ZIPFoundation.o" ]]; then
  flags+=("$zip/ZIPFoundation.o")
else
  flags+=("$zip"/ZIPFoundation.build/*.swift.o)
fi
avatars=(../ios/Sources/ATUI/Avatars/{agentteams,animal-*,open-peeps-*}.png)
if [[ "${1:-}" == test || "${1:-}" == snapshot ]]; then
  cp "${avatars[@]}" "$out/"
fi
if [[ "${1:-}" == test ]]; then
  swiftc "${flags[@]}" -D SNAPSHOT Sources/Core/*.swift Sources/*.swift Tests/*Checks.swift -o "$out/Checks"
  exec "$out/Checks"
fi
if [[ "${1:-}" == snapshot ]]; then
  cp ../ios/Sources/ATUI/Brand/Tool*.png ../ios/Sources/ATUI/Avatars/childbot-*.png WorkspaceNight.webp ../ios/Sources/ATUI/Brand/AgentTeamsBrand.png "$out/"
  swiftc "${flags[@]}" -D SNAPSHOT -D SAMPLE_AVATARS Sources/Core/*.swift Sources/*.swift Tests/Snapshot.swift -o "$out/Snapshot"
  exec "$out/Snapshot" "$out"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp "${avatars[@]}" "$app/Contents/Resources/"
cp ../ios/Sources/ATUI/Brand/Tool*.png AgentTeams.icns WorkspaceNight.webp ../ios/Sources/ATUI/Brand/AgentTeamsBrand.png ../ios/Sources/ATUI/Avatars/childbot-*.png "$app/Contents/Resources/"
swiftc "${flags[@]}" -module-name AgentTeams Sources/Core/*.swift Sources/*.swift -o "$app/Contents/MacOS/AgentTeams"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
