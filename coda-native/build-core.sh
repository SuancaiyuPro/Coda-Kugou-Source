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
# A mobile QR attempt has its own disposable client. Carry server cookies
# through the challenge only, and tolerate short iOS network interruptions.
qr=Path("plugins/netease/login_qr.go")
src=qr.read_text()
def replaceQR(old,new):
    global src
    assert src.count(old)==1,old
    src=src.replace(old,new)
replaceQR('"net/http"', '"net/http"\n "net/http/cookiejar"\n "errors"\n "net"')
replaceQR('unikey, err := n.client.CreateQRCodeKey(ctx)', '''jar, err := cookiejar.New(nil)
    if err != nil { return nil,err }
    n.client.baseData.Client.Jar = jar
    unikey, err := n.client.CreateQRCodeKey(ctx)''')
replaceQR('func (n *NeteasePlatform) StartQRLogin', '''type qrUserAgentKey struct{}
func (n *NeteasePlatform) StartQRLogin''')
replaceQR('unikey, err := n.client.CreateQRCodeKey(ctx)', '''ua := chooseUserAgent()
    unikey, err := n.client.CreateQRCodeKey(context.WithValue(ctx, qrUserAgentKey{}, ua))''')
replaceQR('pollCtx, cancel := context.WithCancel(ctx)','pollCtx, cancel := context.WithCancel(context.WithValue(ctx, qrUserAgentKey{}, ua))')
replaceQR('req.Header.Set("User-Agent", chooseUserAgent())','''ua,_ := ctx.Value(qrUserAgentKey{}).(string)
    if ua=="" { ua=chooseUserAgent() }
    req.Header.Set("User-Agent", ua)''')
replaceQR('return &neteaseQRCheckResult{Response: &resp, Cookies: cookies}, nil','''if resp.Code==200 || resp.Code==0 {
        var envelope struct { Data neteaseQRCheckResponse `json:"data"` }
        if json.Unmarshal(body,&envelope)==nil && envelope.Data.Code!=0 {
            if envelope.Data.Cookie=="" { envelope.Data.Cookie=resp.Cookie }
            resp=envelope.Data
        }
    }
    return &neteaseQRCheckResult{Response: &resp, Cookies: cookies}, nil''')
replaceQR('skipInitialPending := true','skipInitialPending := true\n failures,unknown := 0,0')
replaceQR('onUpdate(platform.QRLoginUpdate{}, err)', '''var transient net.Error
                if failures < 3 && (errors.As(err,&transient) || errors.Is(err,io.ErrUnexpectedEOF) || errors.Is(err,io.EOF)) {
                    failures++
                    select {
                    case <-pollCtx.Done(): return
                    case <-time.After(time.Duration(failures)*time.Second): continue
                    }
                }
                onUpdate(platform.QRLoginUpdate{}, err)''')
replaceQR('resp := result.Response','''failures = 0
            resp := result.Response
            if resp.Code < 800 || resp.Code > 803 {
                unknown++
                stop := unknown >= 5
                switch resp.Code {
                case 401,403,429,-460,-462: stop=true
                }
                onUpdate(platform.QRLoginUpdate{State:"qrCheck",Message:fmt.Sprint(resp.Code),Final:stop},nil)
                if stop { return }
                select {
                case <-pollCtx.Done(): return
                case <-time.After(time.Duration(unknown+1)*time.Second): continue
                }
            }
            if unknown>0 {
                unknown=0
                skipInitialPending=false
                lastState=""
            }''')
replaceQR('return body, resp.Cookies(), nil','''cookies := resp.Cookies()
    if client.Jar != nil && strings.Contains(req.URL.Path, "/qrcode/client/login") {
        for _, c := range client.Jar.Cookies(req.URL) { if c.Name=="MUSIC_U" && !strings.Contains(string(body),"MUSIC_U=") { cookies = append(cookies,c) } }
    }
    return body, cookies, nil''')
qr.write_text(src)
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
gofmt -w plugins/netease/login_qr.go plugins/soda/client.go mcprobe/*.go plugins/kugou/coda_source.go
go get -tool "golang.org/x/mobile/cmd/gobind@$MOBILE" "golang.org/x/mobile/cmd/gomobile@$MOBILE"
go install golang.org/x/mobile/cmd/{gomobile,gobind}
PROBE_LIVE=0 go test -mod=mod -v -count=1 ./mcprobe | tee "$ROOT/dist/GoTests.txt"
cp LICENSE "$ROOT/dist/MusicBot-LICENSE.txt"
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
