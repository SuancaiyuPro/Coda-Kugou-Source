#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Build signed-by-nobody test app on a macOS host with Xcode and Go.
set -euo pipefail
cd "$(dirname "$0")"
P="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
OUT="$P/out"
mkdir -p "$OUT" "$TMP/bin"
REV=05df3b4755595b52a07d4e4b4a99af12dae51718
MOBILE=8278c22f72ca5265d495839eebb0f0512978cd6e
export GOBIN="$TMP/bin" PATH="$TMP/bin:$PATH" GOWORK=off
export GOFLAGS=-buildvcs=false
go version
xcodebuild -version
git init -q "$TMP/upstream"
cd "$TMP/upstream"
git fetch --no-tags --depth=1 https://github.com/liuran001/MusicBot-Go.git "$REV"
git checkout --detach -q FETCH_HEAD
test "$(git rev-parse HEAD)" = "$REV"
cp -R "$P/mobile" ./mcprobe
gofmt -w mcprobe/*.go
echo "Building the pinned Go tools and six real platform packages"
go get -tool "golang.org/x/mobile/cmd/gobind@$MOBILE" "golang.org/x/mobile/cmd/gomobile@$MOBILE"
go install golang.org/x/mobile/cmd/{gomobile,gobind}
PROBE_LIVE="${PROBE_LIVE:-${CI:+1}}" go test -mod=mod -v -count=1 ./mcprobe
go list -deps ./mcprobe > "$TMP/compiled.txt"
grep 'MusicBot-Go/plugins/' "$TMP/compiled.txt"
echo "Building Apple frameworks"
gomobile bind -iosversion=16.0 -target=ios/arm64,iossimulator/arm64 -trimpath -ldflags="-s -w" -o "$TMP/MusicCore.xcframework" ./mcprobe
cd "$TMP"
XC="$TMP/MusicCore.xcframework"
plutil -p "$XC/Info.plist"
device="$XC/ios-arm64"
sim="$XC/ios-arm64-simulator"
for dir in "$device" "$sim"; do
    lipo "$dir/MusicCore.framework/MusicCore" -verify_arch arm64
    grep -E 'Probe(Check|Search|Inspect|Begin|Progress|Cancel|Forget)' "$dir"/MusicCore.framework/Headers/*.h
done
cp "$P/Probe.swift" .
cp "$P/Smoke.swift" .
cp "$P/Bridge.swift" "$P/Model.swift" "$P/Library.swift" .
cp "$P"/README.md .
cp "$TMP/upstream/LICENSE" MusicBot-LICENSE
cp -R "$TMP/upstream/mcprobe" ./mobile
cp "$P/build.sh" .
cp "$P/Info.plist" .
cp "$P/Icon.swift" .
cp "$TMP/upstream/go.mod" pinned.mod
cp "$TMP/upstream/go.sum" pinned.sum
# The Go archive uses Security and SystemConfiguration through cgo.
common=(-swift-version 5 -parse-as-library -O -framework Security -framework CoreFoundation -framework Foundation -framework SystemConfiguration -framework MusicCore)
APP="Payload/MusicCoreProbe.app"
mkdir -p "$APP"
cp Info.plist "$APP/"
cp MusicBot-LICENSE "$APP/MusicBot-LICENSE.txt"
xcrun --sdk macosx swift Icon.swift "$APP"
plutil -lint "$APP/Info.plist"
echo "Compiling and linking actual SwiftUI app for iPhone"
xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios16.0 -F "$device" "${common[@]}" Probe.swift Bridge.swift Library.swift Model.swift -o "$APP/MusicCoreProbe"
chmod +x "$APP/MusicCoreProbe"
if codesign -d "$APP/MusicCoreProbe" >/dev/null 2>&1; then codesign --remove-signature "$APP/MusicCoreProbe"; fi
file "$APP/MusicCoreProbe"
xcrun vtool -show-build "$APP/MusicCoreProbe"
otool -L "$APP/MusicCoreProbe"
if otool -L "$APP/MusicCoreProbe" | grep -q 'MusicCore.framework/'; then echo 'Unexpected dynamic dependency'; exit 1; fi
zip -qr "$OUT/MusicCore-Probe-0.2.0-unsigned.ipa" Payload
unzip -tq "$OUT/MusicCore-Probe-0.2.0-unsigned.ipa"
echo "Linking Swift bridge to the simulator slice"
xcrun --sdk iphonesimulator swiftc -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target arm64-apple-ios16.0-simulator -F "$sim" "${common[@]}" Smoke.swift Bridge.swift -o Smoke
xcrun vtool -show-build Smoke
codesign --force --sign - Smoke
# Execute a separate, non-UI Swift verifier. No physical devices are accessed.
UDID="$(xcrun simctl list devices available --json | python3 -c 'import sys,json; print(next((d["udid"] for k,v in json.load(sys.stdin)["devices"].items() if ".iOS-" in k for d in v if d["name"].startswith("iPhone")), ""))')"
if [ -n "$UDID" ]; then
    echo "Running Swift -> Go -> Swift in the iOS simulator"
    xcrun simctl boot "$UDID" || xcrun simctl list devices booted | grep -F "$UDID"
    xcrun simctl bootstatus "$UDID" -b
    xcrun simctl spawn "$UDID" "$TMP/Smoke"
    echo "Launch the full simulator UI"
    SIMAPP="$TMP/MusicCoreProbe.app"
    cp -R "$APP" "$SIMAPP"
    plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$SIMAPP/Info.plist"
    xcrun --sdk iphonesimulator swiftc -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target arm64-apple-ios16.0-simulator -F "$sim" "${common[@]}" Probe.swift Bridge.swift Library.swift Model.swift -o "$SIMAPP/MusicCoreProbe"
    codesign --force --sign - "$SIMAPP"
    xcrun simctl install "$UDID" "$SIMAPP"
    xcrun simctl launch "$UDID" app.suancaiyupro.musiccore.probe
    sleep 6
    xcrun simctl io "$UDID" screenshot "$TMP/Preview.png"
    xcrun simctl terminate "$UDID" app.suancaiyupro.musiccore.probe
    echo "PASS: SwiftUI app installed, launched and terminated on the simulator"
else
    echo "::warning::No iOS runtime found. Simulator linking only."
fi
zip -qry "$OUT/MusicCore-XCFramework-0.2.0.zip" MusicCore.xcframework Bridge.swift Smoke.swift Probe.swift Library.swift Model.swift mobile Icon.swift Info.plist README.md build.sh MusicBot-LICENSE pinned.mod pinned.sum compiled.txt
if test -f Preview.png; then zip -q "$OUT/MusicCore-XCFramework-0.2.0.zip" Preview.png; fi
cd "$OUT"
ls -lh
shasum -a 256 *.zip *.ipa
