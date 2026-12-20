#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
test -d source/MusicCore.xcframework
python3 coda-native/apply.py source
VENDOR="$TMP/enhancements"
git init -q "$VENDOR"
git -C "$VENDOR" remote add origin https://github.com/91vrvd/Coda.git
git -C "$VENDOR" fetch --depth=1 --no-tags --filter=blob:none origin e443c6414053b45e56edd633528bbd9b2c3173db
git -C "$VENDOR" checkout FETCH_HEAD -- Sources/Coda/Core/Recognition Sources/Coda/Core/Storage/MergedCollectionStore.swift Sources/Coda/Core/System/DisplayRefreshPolicy.swift Sources/Coda/Features/Player/{RippleCoverTransition,NowPlayingFluidBackground}.swift
python3 coda-native/experience.py source "$VENDOR/Sources/Coda"
python3 coda-native/cover-ripple.py source
python3 coda-native/experience-tests.py source > "$TMP/ExperienceTests.swift"
xcrun swift "$TMP/ExperienceTests.swift"
cp coda-native/Enhancements.md source/ThirdPartyNotices/
sed "s/^#if os(iOS)/#if true/;s/^[[:space:]]*#if os(iOS)/#if true/" source/Sources/Coda/Core/Player/AudioSources/CustomSource/CustomSourceResults.swift > "$TMP/results.swift"
cat coda-native/cache-tests.swift "$TMP/results.swift" > "$TMP/CacheTests.swift"
xcrun swiftc -parse-as-library "$TMP/CacheTests.swift" -o "$TMP/cache-tests"
"$TMP/cache-tests"
cat coda-native/swift/MusicCoreRanking.swift coda-native/swift/MusicCoreNaming.swift coda-native/quality-tests.swift > "$TMP/main.swift"
xcrun swift "$TMP/main.swift"
xcrun swiftc -parse-as-library coda-native/swift/MusicCoreProbePool.swift coda-native/probe-tests.swift -o "$TMP/probe-tests"
"$TMP/probe-tests"
cd source
cp "$ROOT/dist/MusicBot-LICENSE.txt" ThirdPartyNotices/MusicBot-Go-LICENSE.txt
git diff --exit-code -- Sources/Coda/Features/Home   Sources/Coda/Features/Pages/MusicAccountsSection.swift Sources/Coda/Core/Plugins/PluginManager.swift   Sources/Coda/Core/API/Shared/Platform/PlatformRegistry.swift
git diff --check
echo "Verified the original home, platform registry, and Coda accounts are unchanged"
DD="$TMP/derived"
echo "Building Coda iOS with the native framework"
xcodebuild -workspace ios/CodaIOS.xcworkspace -scheme CodaIOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS= DEVELOPMENT_TEAM= \
  CODA_BUNDLE_IDENTIFIER=app.suancaiyupro.codamusiccore 'CODA_APP_NAME=Coda MC' \
  MARKETING_VERSION=0.4.3 CURRENT_PROJECT_VERSION=52 \
  'OTHER_LDFLAGS=$(inherited) -framework Security -framework SystemConfiguration' \
  build > "$TMP/build.log" 2>&1 || {
    (grep -E 'error:|[Uu]ndefined symbols|incompatible|^ld:|BUILD FAILED' "$TMP/build.log" | cut -c1-350 | sort -u | head -65) || :
    tail -14 "$TMP/build.log" | cut -c1-260
    exit 1
  }
grep -E 'BUILD SUCCEEDED|MusicCore(Source|Download|Accounts).swift:.*warning:' "$TMP/build.log" |cut -c1-260 | sort -u || :
cd "$TMP"
mkdir -p Payload
APP=Payload/CodaIOS.app
cp -R "$DD/Build/Products/Release-iphoneos/CodaIOS.app" "$APP"
BIN="$APP/CodaIOS"
if codesign -d "$BIN" >/dev/null 2>&1; then codesign --remove-signature "$BIN"; fi
if test -f "$APP/Frameworks/MusicCore.framework/MusicCore" && file "$APP/Frameworks/MusicCore.framework/MusicCore" | grep -q 'archive'; then
    rm -rf "$APP/Frameworks/MusicCore.framework"
fi
lipo "$BIN" -verify_arch arm64
file "$BIN"
plutil -lint "$APP/Info.plist"
for key in CFBundleDisplayName CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
   plutil -extract "$key" raw -o - "$APP/Info.plist"
done
xcrun vtool -show-build "$BIN"
otool -L "$BIN" > "$TMP/libs.txt"
if grep -q 'MusicCore.framework/' "$TMP/libs.txt"; then echo "Dynamic dependency unexpected";exit 1;fi
LC_ALL=C grep -aq 'MusicBot-Go/mcprobe' "$BIN"
echo 'Verified statically linked MusicCore'
zip -qry "$ROOT/dist/Coda-MusicCore-0.4.3-unsigned.ipa" Payload
unzip -tq "$ROOT/dist/Coda-MusicCore-0.4.3-unsigned.ipa"
cd "$ROOT"
cd dist
{
  shasum -a 256 Coda-MusicCore-0.4.3-unsigned.ipa
  echo "Coda revision: $(git -C ../source rev-parse HEAD)"
  echo "Custom source revision: $(git -C .. rev-parse HEAD)"
  cat GoTests.txt
} > diagnostics.txt
