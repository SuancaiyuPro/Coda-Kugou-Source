// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "bytes"
    "context"
    "io"
    "net/http"
    "os"
    "path/filepath"
    "testing"

    "github.com/liuran001/MusicBot-Go/bot/platform"
)

func TestKuwoDedicatedFLAC(t *testing.T) {
    previous := cdn
    cdn = responder(func(req *http.Request) (*http.Response, error) {
        header := http.Header{"Content-Range": {"bytes 0-41/100"}}
        return &http.Response{StatusCode:206, Header:header, ContentLength:42,
            Body:io.NopCloser(bytes.NewReader(kuwoFLACFixture()[:42]))},nil
    })
    defer func(){cdn=previous}()
    raw := "https://audio.example.com/song.flac"
    info := platform.DownloadInfo{URL:raw, Size:80, Format:"flac"}
    info.Downloader = func(ctx context.Context, info *platform.DownloadInfo, dest string, progress func(int64,int64)) (int64,error) {
        if err := os.WriteFile(dest,kuwoFLACFixture(),0600);err!=nil {return 0,err}
        progress(80,100)
        return 80,nil
    }
    r,err:=checkKuwoFLAC(context.Background(), info,raw,10)
    if err!=nil {t.Fatal(err)}
    if !r.DownloadOnly || r.Quality!="hires" || r.Size!=80 {t.Fatalf("bad offer: %+v",r.offer)}
    key:=publish(r).Ticket
    if !OfferAvailable(key) || Stream(key)!="" {t.Fatal("download should never expose a stream")}
    dir:=t.TempDir()
    if status:=Begin(key,dir);status!="running"{t.Fatal(status)}
    p:=final(t,key)
    if p.Status!="ok" || p.Bytes!=80 || p.Total!=80{t.Fatalf("bad result: %+v",p)}
    data,err:=os.ReadFile(filepath.Join(dir,key+".flac"))
    if err!=nil||!bytes.Equal(data,kuwoFLACFixture()) {t.Fatal("wrong FLAC result",err)}

    r.info.Downloader=func(ctx context.Context, _ *platform.DownloadInfo, dest string, _ func(int64,int64))(int64,error){
        data:=kuwoFLACFixture()
        data[0]='!'
        return 80,os.WriteFile(dest,data,0600)
    }
    next:=filepath.Join(dir,"invalid.flac")
    if err:=saveKuwoFLAC(context.Background(),r,next,&job{});reason(err)!="changed"{t.Fatal("wanted changed prefix",err)}
    if _,err:=os.Stat(next);!os.IsNotExist(err){t.Fatal("invalid file was published")}
}

func kuwoFLACFixture() []byte {
    b:=make([]byte,80)
    copy(b,"fLaC")
    b[18]=23
    b[19]=112
    b[20]=1
    b[21]=112
    return b
}
