// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "encoding/json"
    "io"
    "net/http"
    "strings"
    "testing"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
)

// Exercise the upstream QR and player adapters, replacing only HTTP I/O.
func neteaseFixture(t *testing.T, authenticated bool, limit bool) string {
    t.Helper()
    old:=http.DefaultTransport
    t.Cleanup(func(){http.DefaultTransport=old})
    polls:=0
    var ua string
    http.DefaultTransport=responder(func(r *http.Request)(*http.Response,error){
        header:=make(http.Header)
        var data string
        switch r.URL.Path {
        case "/weapi/login/qrcode/unikey":
            ua=r.UserAgent()
            header.Add("Set-Cookie","qr_test=attempt; Path=/; Secure")
            data=`{"code":200,"data":{"unikey":"example"}}`
        case "/weapi/login/qrcode/client/login":
            if c,e:=r.Cookie("qr_test");e!=nil || c.Value!="attempt"{t.Error("lost challenge cookie")}
            if ua=="" || ua!=r.UserAgent(){t.Error("changed QR client")}
            polls++
            if limit {data=`{"code":429}`;break}
            if authenticated && polls==1{return nil,io.ErrUnexpectedEOF}
            if authenticated && polls==2{data=`{"code":503}`;break}
            if authenticated && polls==3{data=`{"code":200,"data":{"code":801}}`;break}
            if authenticated && polls==4{data=`{"code":802}`;break}
            if authenticated {header.Add("Set-Cookie","MUSIC_U=fixture; Path=/; Secure")}
            data=`{"code":200,"data":{"code":803}}`
        case "/eapi/song/enhance/player/url/v1":
            if c,e:=r.Cookie("MUSIC_U");e!=nil || c.Value!="fixture"{t.Error("lost account on URL request")}
            data=`{"code":200,"data":[{"id":42,"url":"https://example.org/mock","type":"flac","br":920000,"level":"lossless","expi":600}]}`
        default:t.Error("unexpected endpoint");return nil,io.EOF
        }
        return &http.Response{StatusCode:200,Header:header,Body:io.NopCloser(strings.NewReader(data)),Request:r},nil
    })
    var q challenge
    if json.Unmarshal([]byte(LoginOpen("netease")),&q)!=nil || q.Handle=="" || q.Image=="" {t.Fatal("QR generation")}
    t.Cleanup(func(){LoginClose(q.Handle)})
    for deadline:=time.Now().Add(12*time.Second);time.Now().Before(deadline);{
        state:=LoginState(q.Handle)
        if state!="pending" && state!="scanned" && state!="qrRetry:503"{return q.Handle}
        time.Sleep(20*time.Millisecond)
    }
    t.Fatal("QR timeout")
    return ""
}

func TestNeteaseQRDownload(t *testing.T){
    h:=neteaseFixture(t,true,false)
    secret:=LoginSecret(h,"netease")
    LoginClose(h)
    if !RestoreAccount("netease",secret){t.Fatal("restore")}
    defer Logout("netease")
    for _,s:=range sources(){
        if s.name!="netease"{continue}
        info,err:=s.p.GetDownloadInfo(context.Background(),"42",platform.QualityHiRes)
        if err!=nil || info==nil || info.Quality!=platform.QualityLossless || info.Bitrate!=920 {t.Fatal("actual quality")}
        return
    }
    t.Fatal("missing provider")
}

func TestNeteaseMissingSession(t *testing.T){
    h:=neteaseFixture(t,false,false)
    if LoginState(h)!="noSession" || LoginSecret(h,"netease")!="" {t.Fatal("accepted guest")}
    if RestoreAccount("netease",`{"music_u":"fixture","cookie":"MUSIC_A=guest"}`){t.Fatal("restored guest")}
}

func TestNeteaseQRLimit(t *testing.T){
    h:=neteaseFixture(t,false,true)
    if LoginState(h)!="qrStopped:429" || LoginSecret(h,"netease")!="" {t.Fatal("unexpected rate limit handling")}
}
