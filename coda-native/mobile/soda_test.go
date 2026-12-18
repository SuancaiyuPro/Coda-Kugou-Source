// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "bytes"
    "context"
    "encoding/binary"
    "encoding/json"
    "net/http"
    "net/http/httptest"
    "os"
    "path/filepath"
    "testing"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/soda"
)

func TestSodaAccount(t *testing.T) {
    defer Logout("soda")
    if RestoreAccount("soda", "{}") || RestoreAccount("soda", `{"sessionid":"badvalue; another=1"}`) {t.Fatal("accepted invalid session")}
    if !RestoreAccount("soda", `{"sessionid":"fake-session-1234"}`) || active.clients["soda"]==nil {t.Fatal("restore")}
    Logout("soda")
    if active.clients["soda"]!=nil {t.Fatal("session retained")}
}

func TestSodaTransfer(t *testing.T) {
    old:=cdn
    defer func(){cdn=old; Logout("soda")}()
    data:=make([]byte,600000)
    binary.BigEndian.PutUint32(data,24)
    copy(data[4:],"ftypM4A ")
    binary.BigEndian.PutUint32(data[24:],120)
    copy(data[28:],"moov")
    copy(data[40:],"enca")
    binary.BigEndian.PutUint32(data[64:],50)
    copy(data[68:],"dfLa")
    data[79]=34
    binary.BigEndian.PutUint64(data[90:],uint64(96000)<<44|uint64(23)<<36)
    binary.BigEndian.PutUint32(data[144:],uint32(len(data)-144))
    copy(data[148:],"mdat")
    cdn=responder(func(req *http.Request)(*http.Response,error){
        if req.Header.Get("Cookie")!="" || req.Header.Get("X-Soda-Play-Auth")!="" {t.Error("private header forwarded")}
        if req.URL.Path=="/fail" {return nil,issue("http403")}
        w:=httptest.NewRecorder()
        http.ServeContent(w,req,"audio.mp4",time.Time{},bytes.NewReader(data))
        return w.Result(),nil
    })
    url:="https://media.example.org/song"
    info:=platform.DownloadInfo{URL:url,Size:int64(len(data)),Headers:map[string]string{"Cookie":"secret","X-Soda-Play-Auth":"test-only"}}
    info.Downloader=soda.NewClient("",time.Second,silent{}).DownloadAndDecrypt
    r,err:=inspectMedia(context.Background(),info,url,30,true)
    if err!=nil {t.Fatal(err)}
    r.owner="soda"
    key:=publish(r).Ticket
    out,_:=json.Marshal(r.offer)
    if bytes.Contains(out,[]byte("test-only")) || Stream(key)!="" || r.sodaAuth!="test-only" || !r.DownloadOnly || r.Quality!="hires" || r.Format!="m4a" {t.Fatal("offer")}
    dir:=t.TempDir()
    if Begin(key,dir)!="running" || final(t,key).Status!="sodaDecode" {t.Fatal("invalid encrypted payload accepted")}
    if _,err:=os.Stat(filepath.Join(dir,key+".m4a")); !os.IsNotExist(err){t.Fatal("published failed download")}
    copy(data[40:],"mp4a")
    clear,err:=inspectMedia(context.Background(),info,url,30,true)
    if err!=nil{t.Fatal(err)}
    clear.owner="soda"
    clear.link="https://media.example.org/fail"
    key=publish(clear).Ticket
    if Begin(key,dir)!="running" || final(t,key).Status!="ok" {t.Fatal("backup failed")}
    got,e:=os.ReadFile(filepath.Join(dir,key+".m4a"))
    if e!=nil || !bytes.Equal(data,got) {t.Fatal("staging")}
    Logout("soda")
    if OfferAvailable(key){t.Fatal("logout")}
    copy(data[40:],"enca")
    moov:=bytes.Clone(data[24:144])
    copy(data[24:],data[144:])
    copy(data[len(data)-120:],moov)
    tail,err:=inspectMedia(context.Background(),info,url,30,true)
    if err!=nil || tail.sodaAuth!="test-only" || tail.Quality!="hires" {t.Fatal("trailing movie",err)}
    copy(data[24:144],moov)
    delete(info.Headers,"X-Soda-Play-Auth")
    if _,err:=sodaOffer(data,data[24:144],info.Size,30,info,url); reason(err)!="auth" {t.Fatal("missing permission")}
    copy(data[40:],"mp4a")
    copy(data[68:],"esds")
    copy(data[300:],"enca")
    a,err:=sodaOffer(data,data[24:144],info.Size,30,info,url)
    if err!=nil || a.Quality=="hires" || a.Quality=="lossless" {t.Fatal("misclassified AAC")}
}

func TestSodaAccountOffer(t *testing.T) {
    old:=cdn
    defer func(){cdn=old;Logout("soda")}()
    if !RestoreAccount("soda",`{"sessionid":"test-only-1234"}`){t.Fatal("restore")}
    epoch:=SessionVersion("soda")
    data:=append([]byte("ID3"),make([]byte,320000)...)
    count:=0
    cdn=responder(func(req *http.Request)(*http.Response,error){
        count++
        if req.Header.Get("Cookie")!="" || req.Header.Get("X-Soda-Play-Auth")!="" {t.Error("private headers")}
        w:=httptest.NewRecorder()
        http.ServeContent(w,req,"audio.mp3",time.Time{},bytes.NewReader(data))
        return w.Result(),nil
    })
    url:="https://media.douyinvod.com/audio"
    ask:=func(link string,duration int64)offer{
        var o offer
        if json.Unmarshal([]byte(SodaAccountOffer(link,"",20000,duration,epoch)),&o)!=nil{t.Fatal("bad offer")}
        return o
    }
    if ask(url,10000).Status!="preview" || ask("https://notdouyinvod.com/audio",20000).Status!="link" || count!=0 {t.Fatal("unchecked input")}
    o:=ask(url,20000)
    if o.Status!="ok" || !o.DownloadOnly || Stream(o.Ticket)!="" {t.Fatal(o.Status)}
    dir:=t.TempDir()
    if Begin(o.Ticket,dir)!="running"{t.Fatal("begin")}; if result:=final(t,o.Ticket);result.Status!="ok"{t.Fatal("download",result.Status)}
    Logout("soda")
    if OfferAvailable(o.Ticket) || ask(url,20000).Status!="expired" {t.Fatal("stale login")}
}
