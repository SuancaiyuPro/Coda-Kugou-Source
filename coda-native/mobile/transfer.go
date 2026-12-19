// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "crypto/md5"
    "encoding/hex"
    "errors"
    "io"
    "os"
    "path/filepath"
    "strings"
    "sync"
    "sync/atomic"
    "time"
)

type progress struct{
    Status string
    Bytes,Total int64
}

type job struct {
    done,total atomic.Int64
    state atomic.Value
    cancel context.CancelFunc
}
func (j *job) snapshot() progress {
    return progress{j.state.Load().(string),j.done.Load(),j.total.Load()}
}
var jobs sync.Map

// Begin uses a short-lived reference produced by Inspect. A CDN URL is never
// accepted from the user, placed in a report, or persisted in the library.
func Begin(key,folder string) string {
    cache.Lock()
    r:=cache.items[key]
    cache.Unlock()
    if r==nil || !r.expires.After(time.Now()) {return "expired"}
    if !filepath.IsAbs(folder) {return "storage"}
    ctx,stop:=context.WithTimeout(context.Background(),10*time.Minute)
    j:=&job{cancel:stop}
    j.state.Store("running")
    j.total.Store(r.Size)
    if _,exists:=jobs.LoadOrStore(key,j);exists {stop();return "busy"}
    go func(){
        defer stop()
        defer func(){if recover()!=nil { j.state.Store("adapter") }}()
        target:=filepath.Join(folder,key+"."+r.Format)
        err:=save(ctx,r,target,j)
        if ctx.Err()!=nil {
            if err==nil {os.Remove(target)}
            err=ctx.Err()
        }
        j.state.Store(reason(err))
        time.AfterFunc(20*time.Minute,func(){jobs.CompareAndDelete(key,j)})
    }()
    return "running"
}

func Progress(key string) string {
    if v,ok:=jobs.Load(key);ok{return encode(v.(*job).snapshot())}
    return encode(progress{Status:"missing"})
}
func Cancel(key string) {
    if v,ok:=jobs.Load(key);ok{v.(*job).cancel()}
}
func Forget(key string) {
    if v,ok:=jobs.Load(key);ok && v.(*job).state.Load().(string)!="running" {
        jobs.CompareAndDelete(key,v)
    }
}

type output struct{
    f *os.File
    pos int64
    size int64
    head []byte
    want int
    j *job
}
func (s *output) Write(p []byte)(int,error){
    if s.pos+int64(len(p))>limitSize {return 0,issue("large")}
    if s.size>0 && s.pos+int64(len(p))>s.size {return 0,issue("size")}
    n,e:=s.f.Write(p)
    if e!=nil || n!=len(p){return n,issue("storage")}
    if len(s.head)<s.want { s.head=append(s.head,p[:min(n,s.want-len(s.head))]...) }
    s.pos+=int64(n)
    s.j.done.Store(s.pos)
    return n,nil
}

func save(ctx context.Context,r *resolved,path string,j *job) error {
    if r.sodaMedia {return saveSoda(ctx,r,path,j)}
    if r.DownloadOnly {
        return saveKuwoFLAC(ctx,r,path,j)
    }
    file,e:=os.OpenFile(path,os.O_CREATE|os.O_EXCL|os.O_WRONLY,0600)
    if e!=nil {return issue("storage")}
    keep:=false
    defer func(){file.Close();if !keep{os.Remove(path)}}()
    ob:=&output{f:file,size:r.Size,j:j,want:r.prefixBytes}
    checksum:=md5.New()
    dst:=io.MultiWriter(ob,checksum)
    block:=r.info.MaxChunkSize
    if block<1 {block=8*1024*1024}
    for {
        if e=ctx.Err();e!=nil{return e}
        end:=ob.pos+block-1
        if ob.size>0{end=min(end,ob.size-1)}
        resp,e:=request(ctx,r.info,r.link,ob.pos,end)
        if e!=nil{return e}
        full,n,err:=bounds(resp,ob.pos,end)
        if err!=nil{resp.Body.Close();return err}
        if full>limitSize || (ob.size>0 && full>0 && ob.size!=full){
            resp.Body.Close();return issue("size")
        }
        if full>0 {ob.size=full;j.total.Store(full)}
        part,err:=io.Copy(dst,resp.Body)
        resp.Body.Close()
        if ctx.Err()!=nil{return ctx.Err()}
        if err!=nil {
            if errors.Is(err,io.ErrUnexpectedEOF){return issue("size")}
            return err
        }
        if part<1 || (n>=0 && n!=part){return issue("size")}
        if len(ob.head)==ob.want && hashHead(ob.head)!=r.Prefix {return issue("changed")}
        if resp.StatusCode==200 || ob.pos==ob.size {break}
        if part<4096 && ob.pos<ob.size {return issue("range")}
    }
    if len(ob.head)!=ob.want || ob.pos==0 || (ob.size>0 && ob.pos!=ob.size) {return issue("size")}
    if s:=strings.TrimSpace(r.info.MD5);len(s)==32 && !strings.EqualFold(s,hex.EncodeToString(checksum.Sum(nil))) {return issue("checksum")}
    if file.Close()!=nil {return issue("storage")}
    keep=true
    return nil
}

func saveKuwoFLAC(ctx context.Context, r *resolved, path string, j *job) error {
    if r.info.Downloader==nil || r.Size<42 || r.Size>limitSize {return issue("input")}
    directory,err:=os.MkdirTemp(filepath.Dir(path),".kuwo-")
    if err!=nil{return issue("storage")}
    defer os.RemoveAll(directory)
    temporary:=filepath.Join(directory,"audio.flac")
    info:=r.info
    written,err:=info.Downloader(ctx,&info,temporary,func(n,_ int64){
        j.done.Store(min(max(n,0),r.Size))
    })
    if err!=nil{return err}
    if err=ctx.Err();err!=nil{return err}
    file,err:=os.Open(temporary)
    if err!=nil{return issue("storage")}
    status,statErr:=file.Stat()
    header:=make([]byte,r.prefixBytes)
    _,readErr:=io.ReadFull(file,header)
    file.Close()
    if statErr!=nil || readErr!=nil || !status.Mode().IsRegular() || status.Size()!=r.Size || written!=r.Size {
        return issue("size")
    }
    if hashHead(header)!=r.Prefix {return issue("changed")}
    if err=ctx.Err();err!=nil{return err}
    if err=os.Link(temporary,path);err!=nil{return issue("storage")}
    j.done.Store(r.Size)
    return nil
}

// The owner releases its slot synchronously, even while the worker is
// unwinding. Each attempt writes in a new directory and owns its own job.
func ReleaseTransfer(key string) {
    if v,ok:=jobs.LoadAndDelete(key);ok {v.(*job).cancel()}
}
