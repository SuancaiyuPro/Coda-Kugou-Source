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
cp -R "$ROOT/coda-native/mobile" ./mcprobe
cp "$ROOT"/coda-native/kugou/*.go ./plugins/kugou/
python3 - <<'PY'
from pathlib import Path
# Leave playback on the pinned adapter. Only an explicit download can ask
# for exhigh. Retry higher once on an empty successful response.
kg=Path("plugins/kugou/concept_client.go")
code=kg.read_text()
anchor="vipQuery, _ := c.defaultQuery(state, time.Now(), false)"
assert code.count(anchor)==1
code=code.replace(anchor,"""if CodaExpired(userResp.Status,userResp.Error) || CodaExpired(userResp.Status,userResp.Message) {
        return nil,nil,errCodaExpired
    }
    """+anchor)
anchor="""&vipResp); err != nil {
		return nil, nil, err
	}
	user := &conceptUserDetailData"""
assert code.count(anchor)==1
kg.write_text(code.replace(anchor,"""&vipResp); err != nil || vipResp.ErrCode!=0 {
        vipResp.Data=nil
    }
    user := &conceptUserDetailData"""))
ne=Path("plugins/netease/platform.go")
src=ne.read_text()
signature="func (n *NeteasePlatform) GetDownloadInfo(ctx context.Context, trackID string, quality platform.Quality) (*platform.DownloadInfo, error) {"
assert src.count(signature)==1
src=src.replace(signature,signature+"""
    return n.codaResolve(ctx,trackID,quality,false)
}

func (n *NeteasePlatform) GetCodaDownloadInfo(ctx context.Context, trackID string, quality platform.Quality) (*platform.DownloadInfo, error) {
    return n.codaResolve(ctx,trackID,quality,true)
}

func (n *NeteasePlatform) codaResolve(ctx context.Context, trackID string, quality platform.Quality, download bool) (*platform.DownloadInfo, error) {""")
call="songURL, err := n.client.GetSongURL(ctx, musicID, qualityLevel)"
assert src.count(call)==1
src=src.replace(call,'''if download && quality==platform.QualityHigh { qualityLevel="exhigh" }
    songURL, err := n.client.GetSongURL(ctx, musicID, qualityLevel)
    if err==nil && download && quality==platform.QualityHigh && ctx.Err()==nil && songURL!=nil && songURL.Code==200 {
        empty:=len(songURL.Data)==0
        if !empty {
            first:=songURL.Data[0]
            empty=first.Url=="" && first.FreeTrialInfo==nil && (first.Code==0 || first.Code==200)
        }
        if empty {songURL,err=n.client.GetSongURL(ctx,musicID,"higher")}
    }''')
ne.write_text(src)
# An explicit Hi-Res request should try hi_res ahead of ordinary lossless.
soda=Path("plugins/soda/platform.go")
source=soda.read_text()
start=source.index("case platform.QualityHiRes:")
end=source.index("case platform.QualityHigh:",start)
block=source[start:end]
assert block.count("1000000")==1 and block.count("900000")==1
soda.write_text(source[:start]+block.replace("900000","1100000")+source[end:])
def edit(file, a,b):
    p=Path("mcprobe/"+file+".go")
    t=p.read_text()
    assert t.count(a)==1,a
    p.write_text(t.replace(a,b))
edit('probe','var sources =','var guestSources =')
edit('probe','Search(ctx, keyword, 5)','Search(ctx, keyword, 10)')
edit('probe','len(res.Songs) == 5','len(res.Songs) == 10')
edit('transfer','    r:=cache.items[key]\n    cache.Unlock()', '    defer cache.Unlock()\n    r:=cache.items[key]')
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
python3 "$ROOT/coda-native/soda_mobile.py"
gofmt -w plugins/netease/platform.go plugins/soda/client.go mcprobe/*.go plugins/kugou/coda_source.go
# Use the pinned upstream tag writer in interpreter mode on iOS (no JIT).
go mod download go.senan.xyz/taglib@v0.14.0
cp -R "$(go env GOMODCACHE)/go.senan.xyz/taglib@v0.14.0" "$TMP/taglib"
chmod -R u+w "$TMP/taglib"
python3 - <<'PY'
from pathlib import Path
import os
p=Path(os.environ["TMP"])/"taglib/taglib.go"
src=p.read_text()
assert src.count("wazero.NewRuntimeConfig()")==1
p.write_text(src.replace("wazero.NewRuntimeConfig()", "wazero.NewRuntimeConfigInterpreter()"))
PY
go mod edit -replace="go.senan.xyz/taglib=$TMP/taglib"
go get -tool "golang.org/x/mobile/cmd/gobind@$MOBILE" "golang.org/x/mobile/cmd/gomobile@$MOBILE"
go install golang.org/x/mobile/cmd/{gomobile,gobind}
PROBE_LIVE=0 go test -mod=mod -v -count=1 ./mcprobe | tee "$ROOT/dist/GoTests.txt"
cp LICENSE "$ROOT/dist/MusicBot-LICENSE.txt"
echo "go-taglib v0.14.0 (LGPL-2.1), modified to use wazero interpreter. Source: https://github.com/sentriz/go-taglib/tree/v0.14.0 . Bundled TagLib v2.1.1: https://github.com/taglib/taglib/tree/v2.1.1" >> "$ROOT/dist/MusicBot-LICENSE.txt"
cat "$TMP/taglib/LICENSE" >> "$ROOT/dist/MusicBot-LICENSE.txt"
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
