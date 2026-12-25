#!/bin/bash
set -euo pipefail
mkdir -p Evidence
output="$PWD/Evidence"
tmp="${RUNNER_TEMP:-$(mktemp -d)}"
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  xc=$(ls -d /Applications/Xcode_26*.app | grep -v -Ei 'beta|candidate' | sort -V | tail -1)
  export DEVELOPER_DIR="$xc/Contents/Developer"
fi
xcodebuild -version | tee "$output/xcode.txt"
plutil -lint ElementsCustomer.xcodeproj/project.pbxproj
if [[ "${1:-}" != "--tests" ]]; then
  xcodebuild build -project ElementsCustomer.xcodeproj -scheme ElementsCustomer -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$tmp/Device" CODE_SIGNING_ALLOWED=NO -quiet
  release="$tmp/Device/Build/Products/Release-iphoneos/ElementsCustomer.app"
  ditto -c -k --keepParent "$release" "$output/Unsigned-iPhoneOS.zip"
  plutil -p "$release/Info.plist" | grep -E 'CFBundle(Identifier|ShortVersionString|Version)' | tee "$output/release.txt"
  if [[ "${1:-}" == "--device" ]]; then
    mkdir -p "$tmp/QA/Payload"
    ditto "$release" "$tmp/QA/Payload/ElementsCustomer.app"
    ditto -c -k --keepParent "$tmp/QA/Payload" "$tmp/Elements-device.ipa"
    git rev-parse HEAD > "$tmp/source-revision.txt"
    shasum -a 256 "$tmp/Elements-device.ipa"
    exit 0
  fi
fi
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys
devices=json.load(sys.stdin)["devices"]
print(next(d["udid"] for k in sorted(devices,reverse=True) if ".iOS-" in k for d in devices[k] if d["name"] in ["iPhone 17","iPhone 16","iPhone 16e","iPhone 15","iPhone 17 Pro","iPhone 16 Pro"]))')
xcrun simctl list devices available | grep "$device" | tee "$output/model.txt"
xcrun simctl boot "$device" || xcrun simctl bootstatus "$device" -b
xcrun simctl getenv "$device" SIMULATOR_RUNTIME_VERSION > "$output/runtime.txt" || true
(
for file in LinkChecks CatalogChecks StateChecks CalendarChecks AuthChecks; do
  xcrun swiftc ElementsCustomer/AuthOptions.swift ElementsCustomer/CalendarEvent.swift ElementsCustomer/CustomerState.swift ElementsCustomer/LiveLinks.swift ElementsCustomer/Catalog.swift Tests/$file.swift -o "$tmp/$file"
  "$tmp/$file" | tee -a "$output/checks.txt"
done
) &
contract_pid=$!
# Add UI target only in a disposable folder.
cp -R "$PWD/ElementsCustomer.xcodeproj" "$tmp/ElementsCustomer.xcodeproj"
cp -R ElementsCustomer Tests "$tmp/"
cd "$tmp"
ruby -rxcodeproj -e 'puts Xcodeproj::VERSION' || gem install xcodeproj --user-install -v 1.27.0 --no-document
ruby Tests/AddUITests.rb
cat Tests/CheckoutWalkthrough.swift >> Tests/Walkthrough.swift
project=(-project ElementsCustomer.xcodeproj -scheme CaptureElements -configuration Debug -destination "id=$device" -derivedDataPath "$tmp/UICheck" -parallel-testing-enabled NO)
xcodebuild build-for-testing "${project[@]}" -quiet
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
ditto -c -k --keepParent "$tmp/UICheck/Build/Products/Debug-iphonesimulator/ElementsCustomer.app" "$output/Simulator.zip"
# The deliverable simulator build above uses the normal website.
# Rebuild only the disposable test application with isolated member fixtures.
ELEMENTS_TEMP_PROJECT="$tmp" python3 Tests/SimulatedMember.py
xcodebuild build-for-testing "${project[@]}" -quiet
status=0
xcodebuild test-without-building "${project[@]}" -resultBundlePath "$tmp/Walkthrough.xcresult" 2>&1 | awk '/^Test Case .* (started|passed|failed)/ { print; fflush() }' | tee "$output/ui-progress.txt" || status=$?
xcrun xcresulttool get test-results summary --path "$tmp/Walkthrough.xcresult" > "$output/results.json"
xcrun xcresulttool export attachments --path "$tmp/Walkthrough.xcresult" --output-path "$output/Screens"
cd "$output/.."
wait "$contract_pid" || status=1
exit "$status"
