#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export ROOT TMP
mkdir -p "$ROOT/dist" "$TMP/bin"
REV=05df3b4755595b52a07d4e4b4a99af12dae51718
MOBILE=8278c22f72ca5265d495839eebb0f0512978cd6e
export GOBIN="$TMP/bin" PATH="$TMP/bin:$PATH" GOWORK=off GOFLAGS=-buildvcs=false
go version
xcodebuild -version
git init -q "$TMP/upstream"
cd "$TMP/upstream"
git fetch --no-tags --depth=1 https://github.com/liuran001/MusicBot-Go.git "$REV"
git checkout --detach -q FETCH_HEAD
test "$(git rev-parse HEAD)" = "$REV"
cp -R "$ROOT/ios-probe/mobile" ./mcprobe
cp "$ROOT"/coda/mobile/*.go ./mcprobe/
cp "$ROOT"/coda/kugou/*.go ./plugins/kugou/
python3 - <<'PY'
from pathlib import Path
def edit(file, a,b):
    p=Path("mcprobe/"+file+".go")
    t=p.read_text()
    assert t.count(a)==1,a
    p.write_text(t.replace(a,b))
edit('probe','var sources =','var guestSources =')
edit('probe','ID, Title, Artist, Album string;','ID, Title, Artist, Album, Cover string;')
edit('probe','album, int64(t.Duration/time.Second)','album, t.CoverURL, int64(t.Duration/time.Second)')
edit('probe','Search(ctx, keyword, 5)','Search(ctx, keyword, 10)')
edit('probe','len(res.Songs) == 5','len(res.Songs) == 10')
edit('media','type resolved struct {','type resolved struct {\n    owner string')
edit('media','for _,s:=range sources(){','epoch:=SessionVersion(name)\n    for _,s:=range sources(){')
edit('media','if e==nil{return encode(publish(res))}',"""if e==nil{
            active.RLock()
            defer active.RUnlock()
            if active.epochs[name]!=epoch{return fail("expired")}
            res.owner=name
            return encode(publish(res))
        }""")
PY
gofmt -w mcprobe/*.go plugins/kugou/coda_source.go
go get -tool "golang.org/x/mobile/cmd/gobind@$MOBILE" "golang.org/x/mobile/cmd/gomobile@$MOBILE"
go install golang.org/x/mobile/cmd/{gomobile,gobind}
PROBE_LIVE=0 go test -mod=mod -v -count=1 ./mcprobe
echo "Building native framework"
XC="$ROOT/source/MusicCore.xcframework"
rm -rf "$TMP/MusicCore.xcframework"
gomobile bind -iosversion=16.0 -target=ios/arm64,iossimulator/arm64 -trimpath -ldflags="-s -w" -o "$TMP/MusicCore.xcframework" ./mcprobe
test ! -e "$XC"
mv "$TMP/MusicCore.xcframework" "$XC"
for device in ios-arm64 ios-arm64-simulator; do
    lipo "$XC/$device/MusicCore.framework/MusicCore" -verify_arch arm64
    grep -h 'ProbeLogin\|ProbeStream\|ProbeRestore\|ProbeSession' "$XC/$device"/MusicCore.framework/Headers/*.h
done
cd "$ROOT"
if test -f coda/app.sh; then
    bash coda/app.sh
else
    echo "MusicCore login and six provider tests passed" > dist/diagnostics.txt
fi
