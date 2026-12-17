#!/bin/bash
set -euo pipefail
cd "$ROOT/source"
# Append in the disposable checkout to keep the checked-in Xcode project intact.
cat "$ROOT/coda/tests/MCIntegration.swift" >> Tests/CodaIOSCoreTests/CarPlayTests.swift
UDID="$(xcrun simctl list devices available --json | python3 -c 'import sys,json;print(next(d["udid"] for k,v in json.load(sys.stdin)["devices"].items() if ".iOS-" in k for d in v if d["name"].startswith("iPhone")))' )"
echo "Running isolated Coda integration tests"
xcodebuild test -workspace ios/CodaIOS.xcworkspace -scheme CodaIOSCoreTests \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$TMP/derived" \
  -only-testing:CodaIOSCoreTests/MusicCoreIntegrationTests -parallel-testing-enabled NO \
  'OTHER_LDFLAGS=$(inherited) -framework Security -framework SystemConfiguration' \
  > "$TMP/test.log" 2>&1 || {
    (grep -E 'error:|error |[Uu]ndefined|^ld:|FAIL|failed|recorded an issue|Expectation failed' "$TMP/test.log" | cut -c1-300 | tail -32) || :
    tail -12 "$TMP/test.log" | cut -c1-240
    exit 1
  }
grep -E 'PASS MC |passed|TEST SUCCEEDED' "$TMP/test.log" | tail -20 | tee -a "$ROOT/dist/diagnostics.txt"
grep -q '3 tests.*passed\|passed.*3 tests\|PASS MC Coda offline' "$TMP/test.log"
