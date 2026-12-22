PROJECT = -project AgentTeamsWatch.xcodeproj -scheme AgentTeamsWatch -configuration Debug -derivedDataPath build
CORE = ../ios/Sources/ATCore/*.swift
MODEL = App/Policy.swift App/WatchModel.swift
.PHONY: check ui-check simulator device install-watch preview

check:
	mkdir -p build
	swiftc -j 4 -D DEBUG -package-name AgentTeams $(CORE) $(MODEL) App/WatchService.swift Tests/Checks.swift -o build/Checks
	build/Checks
	node --test Relay/gateway.test.mjs

ui-check:
	@test -n "$(WATCH_ID)" || (echo "Set WATCH_ID to a watchOS simulator UDID"; exit 1)
	xcodebuild -project AgentTeamsWatch.xcodeproj -scheme WatchUITests -configuration Debug -derivedDataPath build -destination 'platform=watchOS Simulator,id=$(WATCH_ID)' -parallel-testing-enabled NO test

simulator:
	xcodebuild $(PROJECT) -destination 'generic/platform=watchOS Simulator' CODE_SIGNING_ALLOWED=NO build

device:
	xcodebuild $(PROJECT) -destination 'generic/platform=watchOS' CODE_SIGNING_ALLOWED=NO build

install-watch:
	@test -n "$(WATCH_ID)" && test -n "$(TEAM_ID)" && test -n "$(BUNDLE_ID)" || (echo "Set WATCH_ID, TEAM_ID and BUNDLE_ID"; exit 1)
	xcodebuild $(PROJECT) -destination 'platform=watchOS,id=$(WATCH_ID)' DEVELOPMENT_TEAM=$(TEAM_ID) PRODUCT_BUNDLE_IDENTIFIER=$(BUNDLE_ID) -allowProvisioningUpdates $(if $(filter 1,$(PUSH)),CODE_SIGN_ENTITLEMENTS=Push.entitlements OTHER_SWIFT_FLAGS="-package-name AgentTeams -D WATCH_PUSH") build
	xcrun devicectl device install app --device "$(WATCH_ID)" build/Build/Products/Debug-watchos/AgentTeamsWatch.app

preview:
	mkdir -p build
	swiftc -j 4 -D DEBUG -package-name AgentTeams $(CORE) $(MODEL) App/WatchViews.swift Tests/Preview.swift -o build/Preview
	cd .. && watchOS/build/Preview watchOS/build
