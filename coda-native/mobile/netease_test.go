// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "encoding/json"
    "errors"
    "io"
    "net/http"
    "strings"
    "testing"

    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/netease"
)

func TestNeteaseWebOnly(t *testing.T){
    var q challenge
    if json.Unmarshal([]byte(LoginOpen("netease")),&q)!=nil || q.State!="webOnly" || q.Handle!="" || q.Image!="" {t.Fatal("native QR enabled")}
    if RestoreAccount("netease",`{"music_u":"fixture","cookie":"MUSIC_A=guest"}`){t.Fatal("restored guest")}
}

func TestNeteaseDownloadLevels(t *testing.T){
    old:=http.DefaultTransport
    defer func(){http.DefaultTransport=old}()
    calls:=0
    http.DefaultTransport=responder(func(r *http.Request)(*http.Response,error){
        if r.URL.Path!="/eapi/song/enhance/player/url/v1"{t.Fatal("unexpected endpoint")}
        if c,e:=r.Cookie("MUSIC_U");e!=nil || c.Value!="fixture"{t.Error("lost account on URL request")}
        calls++
        data:=`{"code":200,"data":[{"url":"https://example.org/mock","type":"mp3","br":320000,"level":"exhigh","expi":600}]}`
        switch calls {
        case 2,3: data=`{"code":200,"data":[]}`
        case 4: data=`{"code":200,"data":[{"url":"https://example.org/mock","type":"mp3","br":192000,"level":"higher","expi":600}]}`
        case 5: data=`{"code":-462,"data":[]}`
        case 6: data=`{"code":200,"data":[{"url":"https://example.org/sample","freeTrialInfo":{"start":0,"end":30}}]}`
        }
        return &http.Response{StatusCode:200,Header:make(http.Header),Body:io.NopCloser(strings.NewReader(data)),Request:r},nil
    })
    if !RestoreAccount("netease",`{"music_u":"fixture"}`){t.Fatal("restore")}
    defer Logout("netease")
    n:=active.clients["netease"].(*netease.NeteasePlatform)
    ctx:=context.Background()
    high:=platform.QualityHigh
    got,err:=n.GetCodaDownloadInfo(ctx,"42",high)
    if err!=nil || got.Bitrate!=320 || calls!=1{t.Fatal("exhigh")}
    // Playback must use a distinct cache key and never run the download fallback.
    if _,err=n.GetDownloadInfo(ctx,"42",high);err==nil || calls!=2{t.Fatal("playback changed")}
    got,err=n.GetCodaDownloadInfo(ctx,"43",high)
    if err!=nil || got.Bitrate!=192 || calls!=4{t.Fatal("fallback")}
    if _,err=n.GetCodaDownloadInfo(ctx,"44",high);err==nil || calls!=5{t.Fatal("retried risk response")}
    if _,err=n.GetCodaDownloadInfo(ctx,"45",high);!errors.Is(err,platform.ErrIncompleteAudio) || calls!=6{t.Fatal("preview")}
}
