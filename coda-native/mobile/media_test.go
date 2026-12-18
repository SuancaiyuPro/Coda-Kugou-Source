// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "bytes"
    "context"
    "crypto/sha256"
    "encoding/hex"
    "encoding/json"
    "fmt"
    "net/http"
    "net/http/httptest"
    "os"
    "path/filepath"
    "strings"
    "sync"
    "testing"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
)

type responder func(*http.Request)(*http.Response,error)
func (f responder) RoundTrip(req *http.Request)(*http.Response,error) {return f(req)}

func final(t *testing.T,token string)progress{
    t.Helper()
    defer Forget(token)
    for i:=0;i<1800;i++ {
        var p progress
        if json.Unmarshal([]byte(Progress(token)),&p)!=nil{t.Fatal("progress decode")}
        if p.Status!="running" {return p}
        time.Sleep(15*time.Millisecond)
    }
    Cancel(token)
    t.Fatal("transfer timeout")
    return progress{}
}

// Exercise a real range-capable HTTPS server using CPython's tiny public audio
// test vector. It is never shipped with the app or copied to the repository.
func TestPublicHTTPS(t *testing.T) {
    if os.Getenv("PROBE_LIVE")!="1" { t.Skip("network disabled") }
    link:="https://raw.githubusercontent.com/python/cpython/v3.12.4/Lib/test/audiodata/pluck-pcm16.wav"
    info:=platform.DownloadInfo{Size:13370, MD5:"263f463cc93d29413dd1955d560cf70b"}
    ctx,cancel:=context.WithTimeout(context.Background(),20*time.Second)
    defer cancel()
    r,err:=checkLink(ctx,info,link,1)
    if err!=nil { t.Skipf("public test server unavailable: %s",reason(err)) }
    key:=publish(r).Ticket
    dir:=t.TempDir()
    if r.Format!="wav" || Begin(key,dir)!="running" { t.Fatal("public start") }
    p:=final(t,key)
    if p.Status!="ok"|| p.Bytes!=13370 || p.Total!=13370 {t.Fatal(p)}
    raw,e:=os.ReadFile(filepath.Join(dir,key+".wav"))
    sum:=sha256.Sum256(raw)
    if e!=nil || hex.EncodeToString(sum[:])!="0c7b9ee51db4a46087da7530ade979f38e5de7a2e068b5a58cc9cc543aa8e394" {t.Fatal("file mismatch")}
    t.Log("HTTPS Range to file, 13370 bytes, SHA-256 verified")
}

func TestPublicSearch(t *testing.T) {
    if os.Getenv("PROBE_LIVE")!="1" {t.Skip("network disabled")}
    var wg sync.WaitGroup
    for _,s:=range sources(){
        s:=s
        wg.Add(1)
        go func(){
            defer wg.Done()
            var list results
            if json.Unmarshal([]byte(Search(s.name,"茉莉花")),&list)!=nil{t.Error("json");return}
            t.Logf("search %s %s count=%d",s.name,list.Status,len(list.Songs))
            if len(list.Songs)>0 {
                item:=list.Songs[0]
                var opt offer
                if json.Unmarshal([]byte(Inspect(s.name,item.ID,"standard",item.Seconds)),&opt)!=nil{t.Error("inspect json");return}
                t.Logf("sample %s %s %s %s",s.name,opt.Status,opt.Format,opt.Quality)
            }
        }()
    }
    wg.Wait()
}

func TestTransfers(t *testing.T) {
    old:=cdn
    defer func(){cdn=old}()
    file:=append([]byte("ID3"),bytes.Repeat([]byte{44},112000)...)
    link:="https://media.example.org/test.mp3"
    info:=platform.DownloadInfo{Size:int64(len(file)), MaxChunkSize:16384}
    for _,mode:=range []string{"complete","cancel","short","changed","checksum","bad-range","wrong-body","no-range","expired","advisory"}{
        t.Run(mode,func(t *testing.T){
            var m sync.Mutex
            phase:=0
            cdn=responder(func(req *http.Request)(*http.Response,error){
                if req.Header.Get("Authorization")!="" || req.Header.Get("Cookie")!="" {return nil,issue("leak")}
                m.Lock()
                phase++
                current:=phase
                m.Unlock()
                w:=httptest.NewRecorder()
                chunk:=bytes.Clone(file)
                if mode=="wrong-body"{chunk=[]byte("<html>not an audio response</html>")}
                if current>1 {
                    switch mode{
                    case "cancel": <-req.Context().Done();return nil,req.Context().Err()
                    case "changed": chunk[5]++
                    case "short":chunk=chunk[:len(chunk)-50]
                    }
                }
                if mode=="no-range" {req.Header.Del("Range")}
                http.ServeContent(w,req,"sample.mp3",time.Time{},bytes.NewReader(chunk))
                res:=w.Result()
                if mode=="bad-range" {res.Header.Set("Content-Range","bytes 9-33/3000")}
                return res,nil
            })
            src:=info
            src.Headers=map[string]string{"Cookie":"should never be forwarded"}
            if mode=="checksum"{src.MD5=strings.Repeat("0",32)}
            if mode=="advisory"{src.Size-=15;src.SizeIsAdvisory=true}
            if mode=="wrong-body"{src.Size=0}
            r,e:=checkLink(context.Background(),src,link,5)
            if mode=="wrong-body" || mode=="bad-range" {if e==nil{t.Error("accepted invalid resource")};return}
            if e!=nil{t.Fatal(e)}
            if mode=="expired"{r.expires=time.Now().Add(-time.Minute)}
            key:=publish(r).Ticket
            dir:=t.TempDir()
            status:=Begin(key,dir)
            if mode=="expired" {if status!="expired"{t.Fatal(status)};return}
            if status!="running"{t.Fatal(status)}
            if mode=="cancel"{Cancel(key)}
            p:=final(t,key)
            expect:=map[string]string{"complete":"ok","advisory":"ok","no-range":"ok","cancel":"canceled","short":"size","changed":"changed","checksum":"checksum"}[mode]
            if p.Status!=expect {t.Fatalf("got %s, want %s",p.Status,expect)}
            b,err:=os.ReadFile(filepath.Join(dir,key+".mp3"))
            if p.Status=="ok" {
                if err!=nil || !bytes.Equal(b,file) || p.Bytes!=info.Size || p.Total!=info.Size {t.Fatal("transfer mismatch")}
            } else if !os.IsNotExist(err){t.Error("partial file kept")}
        })
    }
}

func TestFormatAndFailure(t *testing.T){
    for _,s:=range []string{"file:///x","https://u:p@example.org/f","https://localhost:5000/foo"}{
        if _,e:=webURL(s);e==nil{t.Fatal("accepted invalid link")}
    }
    flac:=make([]byte,48)
    copy(flac,[]byte("fLaC"))
    flac[18]=23; flac[19]=112;flac[20]=1;flac[21]=112
    o,e:=describe(flac,9600000,60,platform.DownloadInfo{})
    if e!=nil || o.Bits!=24 || o.Rate!=96000 || o.Quality!="hires" {t.Fatal(o,e)}
    b:=append([]byte("ID3"),make([]byte,40)...)
    o,e=describe(b,960000,60,platform.DownloadInfo{Quality:platform.QualityHiRes})
    if e!=nil || o.Quality!="standard" || o.Kbps!=128 {t.Fatal(o,e)}
    if reason(fmt.Errorf("wrapped: %w",platform.ErrIncompleteAudio))!="preview"{t.Error("preview")}
    if reason(fmt.Errorf("sensitive url https://example.com/secret"))!="network"{t.Error("leak")}
}

func TestProbePrefix(t *testing.T){
    sample:=bytes.Repeat([]byte{1},512*1024)
    for _,tc:=range []struct{count,limit int64; want int; ok bool}{
        {16,sampleSize,16,true},{-1,sampleSize,32,true},{100,16,16,true},
        {128,sampleSize,0,false},{-1,512*1024+1,0,false},{0,32,0,false},
    } {
        result,err:=probePrefix(bytes.NewReader(sample[:32]),tc.count,tc.limit)
        if (err==nil)!=tc.ok || len(result)!=tc.want {t.Fatal(tc)}
    }
    reader:=bytes.NewReader(sample)
    alloc:=testing.AllocsPerRun(20,func(){
        reader.Reset(sample)
        b,e:=probePrefix(reader,-1,512*1024)
        if e!=nil || len(b)!=len(sample) {t.Fatal("short prefix")}
    })
    t.Logf("512 KiB prefix allocations: %.1f",alloc)
    if alloc>1 {t.Fatal("unexpected growth allocations")}
}
