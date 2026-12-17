#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$ROOT"
python3 coda/apply.py source
cd source
cp "$TMP/upstream/LICENSE" ThirdPartyNotices/MusicBot-Go-LICENSE.txt
DD="$TMP/derived"
echo "Building Coda iOS with the native framework"
xcodebuild -workspace ios/CodaIOS.xcworkspace -scheme CodaIOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS= DEVELOPMENT_TEAM= \
  CODA_BUNDLE_IDENTIFIER=app.suancaiyupro.codamusiccore 'CODA_APP_NAME=Coda MC' \
  MARKETING_VERSION=0.3.0 CURRENT_PROJECT_VERSION=30 \
  'OTHER_LDFLAGS=$(inherited) -framework Security -framework SystemConfiguration' \
  build > "$TMP/build.log" 2>&1 || {
    (grep -E 'error:|[Uu]ndefined symbols|incompatible|^ld:|BUILD FAILED' "$TMP/build.log" | cut -c1-350 | sort -u | head -65) || :
    tail -14 "$TMP/build.log" | cut -c1-260
    exit 1
  }
grep -E 'BUILD SUCCEEDED|MC(Platform|Download|Accounts).swift:.*warning:' "$TMP/build.log" |cut -c1-260 | sort -u || :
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
zip -qry "$ROOT/dist/Coda-MusicCore-0.3.0-unsigned.ipa" Payload
unzip -tq "$ROOT/dist/Coda-MusicCore-0.3.0-unsigned.ipa"
cd "$ROOT"
if test -f coda/package.sh && test -d "$ROOT/source/.git"; then bash coda/package.sh;fi
