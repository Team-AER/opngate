#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift test
if [ -z "${SIMULATOR_ID:-}" ]; then
    SIMULATOR_ID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys,re
devices = json.load(sys.stdin)["devices"]
options = [(tuple(map(int,re.findall("[0-9]+",runtime))),d["udid"])
           for runtime,rows in devices.items() if "iOS-" in runtime
           for d in rows if d["name"].startswith("iPhone")]
if not options or max(options)[0][0]<26: sys.exit("Install an iOS 26 or later iPhone simulator.")
print(max(options)[1])')
fi
xcodebuild -project opngate.xcodeproj -scheme opngate \
    -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
    -parallel-testing-enabled NO test
