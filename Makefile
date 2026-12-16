PROJECT := LloydsWealth.xcodeproj
SCHEME := LloydsWealthApp
BUNDLE_ID := com.lloyds.wealth.demo
DERIVED_DATA := build
SIM_UDID ?= $(shell xcrun simctl list devices booted -j | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; print(next(x["udid"] for v in d.values() for x in v if x["state"]=="Booted"))')
LLOYDS_DISABLE_FAILURE_REPORTS ?= 1
LLOYDS_API_BASE_URL ?= http://127.0.0.1:4010
SCREENSHOT_DIR ?= $(CURDIR)/artifacts/ios

.PHONY: kit-test generate build test run screenshot clean

kit-test:
	swift test --package-path LloydsWealthKit

generate:
	xcodegen generate

build: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination "platform=iOS Simulator,id=$(SIM_UDID)" -derivedDataPath $(DERIVED_DATA) build

test: kit-test build

# Failure reports stay disabled unless LLOYDS_DISABLE_FAILURE_REPORTS=0 is passed explicitly.
# LLOYDS_SKIP_LOGON=1 opens straight on Home.
run: build
	xcrun simctl install $(SIM_UDID) $(DERIVED_DATA)/Build/Products/Debug-iphonesimulator/$(SCHEME).app
	SIMCTL_CHILD_LLOYDS_DISABLE_FAILURE_REPORTS=$(LLOYDS_DISABLE_FAILURE_REPORTS) \
	SIMCTL_CHILD_LLOYDS_ALERT_BASE_URL=$(LLOYDS_ALERT_BASE_URL) \
	SIMCTL_CHILD_LLOYDS_API_BASE_URL=$(LLOYDS_API_BASE_URL) \
	SIMCTL_CHILD_LLOYDS_SKIP_LOGON=$(LLOYDS_SKIP_LOGON) \
	xcrun simctl launch --terminate-running-process $(SIM_UDID) $(BUNDLE_ID)

screenshot:
	mkdir -p $(SCREENSHOT_DIR)
	xcrun simctl io $(SIM_UDID) screenshot $(SCREENSHOT_DIR)/$(or $(NAME),shot).png

clean:
	rm -rf $(DERIVED_DATA) $(PROJECT)
