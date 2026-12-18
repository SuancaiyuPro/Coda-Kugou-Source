// SPDX-License-Identifier: GPL-3.0-only
package probe
import (
    "context"
    "testing"
    "time"
    "github.com/liuran001/MusicBot-Go/bot/platform"
)
func TestAccountIsolation(t *testing.T) {
    for _,v:=range []struct{name string; fields map[string]string}{
      {"kugou",map[string]string{"concept_user_id":"123","concept_token":"test-only","concept_qr_key":"ignore"}},
      {"netease",map[string]string{"cookie":"MUSIC_U=test-only","music_u":"test-only"}},
      {"bilibili",map[string]string{"cookie":"SESSDATA=test-only"}},
    } {
       name:=v.name
       p,ok:=makeClient(name,nil,func(map[string]string)error{return nil}).(platform.QRLoginProvider)
       if !ok||p==nil{t.Fatal("no QR",name)}
       _,stop:=context.WithCancel(context.Background())
       a:=&login{name:name,state:"pending",saved:map[string]string{},stop:stop}
       scans.Store("test",a)
       a.save(v.fields)
       a.update(platform.QRLoginUpdate{State:"scanned"},nil)
       if LoginSecret("test",name)!=""||LoginState("test")!="scanned"{t.Fatal("unconfirmed login")}
       a.update(platform.QRLoginUpdate{State:"success",Final:true},nil)
       if a.saved["concept_qr_key"]!=""||LoginSecret("test","wrong")!="" {t.Fatal("cross-platform leak")}
       raw:=LoginSecret("test",name)
       LoginClose("test")
       if LoginSecret("test",name)!=""||raw==""||!RestoreAccount(name,raw) {t.Fatal("restore",name)}
       var seen bool
       for _,s:=range sources(){if s.name==name && s.p==active.clients[name] {seen=true}}
       if !seen||RestoreAccount(name,"{}"){t.Fatal("invalid client")}
       k:=publish(&resolved{owner:name,link:"https://example.org/1",expires:time.Now().Add(time.Minute),info:platform.DownloadInfo{Headers:map[string]string{"Referer":"https://example.org/","Cookie":"hidden","Authorization":"hidden"}}}).Ticket
       if Stream(k)==""{t.Fatal("missing media")}
       if StreamHeaders(Stream(k))!="{\"Referer\":\"https://example.org/\"}"||StreamHeaders("https://other.example/1")!="{}"{t.Fatal("unexpected playback headers")}
       Logout(name)
       if active.clients[name]!=nil||Stream(k)!=""{t.Fatal("logout failed")}
       for i,s:=range sources(){if s.p!=guestSources()[i].p{t.Fatal("guest client lost")}}
    }
}
func TestCancellation(t *testing.T) {
    ctx,stop:=context.WithCancel(context.Background())
    a:=&login{name:"netease",state:"pending",saved:map[string]string{},stop:stop}
    scans.Store("cancel",a)
    LoginClose("cancel")
    a.update(platform.QRLoginUpdate{State:"success",Final:true},nil)
    if ctx.Err()==nil || LoginSecret("cancel","netease")!="" || LoginState("cancel")!="expired"{t.Fatal("late completion")}
}

func TestMusicCoreBackgroundPlan(t *testing.T){
    url:="https://example.org/song"
    r:=&resolved{offer:offer{Size:50000,Prefix:hashHead([]byte("sample"))},prefixBytes:int(sampleSize),
        link:url,expires:time.Now().Add(time.Minute),info:platform.DownloadInfo{
            MD5:"00001111222233334444555566667777",Headers:map[string]string{"Referer":"https://example.org/"}}}
    k:=publish(r).Ticket
    defer func(){cache.Lock();delete(cache.items,k);cache.Unlock()}()
    if BackgroundPlan(k,url)=="" || BackgroundPlan(k,url+"2")!="" {t.Fatal("ticket binding")}
    r.info.Headers["Cookie"]="private"
    if BackgroundPlan(k,url)!="" {t.Fatal("sensitive headers")}
    r.info.Headers=nil
    r.DownloadOnly=true
    if BackgroundPlan(k,url)!="" {t.Fatal("special downloader")}
    r.DownloadOnly=false
    r.info.MaxChunkSize=1024
    if BackgroundPlan(k,url)!="" {t.Fatal("chunk constraint")}
    r.info.MaxChunkSize=0
    r.expires=time.Now().Add(-time.Minute)
    if BackgroundPlan(k,url)!="" {t.Fatal("expired ticket")}
}
