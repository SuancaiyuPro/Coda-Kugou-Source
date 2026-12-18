// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "io"
    "net/http"
    "os"
    "path/filepath"

    "github.com/liuran001/MusicBot-Go/plugins/soda"
)

// Retain the bot's downloader and retry loop, with the app's HTTPS and
// integrity checks on every primary or backup response.
type sodaTransport struct {
    r *resolved
    j *job
}

func (t sodaTransport) RoundTrip(req *http.Request)(*http.Response,error){
    t.j.done.Store(0)
    res,err:=request(req.Context(),t.r.info,req.URL.String(),0,-1)
    if err!=nil{return nil,err}
    if res.StatusCode!=200 || (res.ContentLength>=0 && res.ContentLength!=t.r.Size) {
        res.Body.Close()
        return nil,issue("size")
    }
    res.Body=&sodaReader{ReadCloser:res.Body,t:t}
    return res,nil
}

type sodaReader struct {
    io.ReadCloser
    t sodaTransport
    n int64
    head []byte
}

func (s *sodaReader) Read(p []byte)(int,error){
    n,err:=s.ReadCloser.Read(p)
    r:=s.t.r
    if len(s.head)<r.prefixBytes {
        s.head=append(s.head,p[:min(n,r.prefixBytes-len(s.head))]...)
        if len(s.head)==r.prefixBytes && hashHead(s.head)!=r.Prefix {return 0,issue("changed")}
    }
    s.n+=int64(n)
    if s.n>r.Size || (err==io.EOF && s.n!=r.Size) {return 0,issue("size")}
    s.t.j.done.Store(s.n)
    return n,err
}

func saveSoda(ctx context.Context,r *resolved,path string,j *job) error {
    if r.info.Downloader==nil || !r.DownloadOnly || r.Size<16 {return issue("input")}
    dir,err:=os.MkdirTemp(filepath.Dir(path),".soda-")
    if err!=nil{return issue("storage")}
    defer os.RemoveAll(dir)
    tmp:=filepath.Join(dir,"audio."+r.Format)
    info:=r.info
    info.URL=r.link
    info.CandidateURLs=nil
    for _,u:=range append([]string{r.info.URL},r.info.CandidateURLs...) {
        if u!="" && u!=info.URL && len(info.CandidateURLs)<2 {info.CandidateURLs=append(info.CandidateURLs,u)}
    }
    info.Headers=map[string]string{"X-Soda-Play-Auth":r.sodaAuth}
    ctx=soda.WithMobileTransport(ctx,sodaTransport{r,j})
    n,err:=info.Downloader(ctx,&info,tmp,nil)
    if ctx.Err()!=nil{return ctx.Err()}
    if err!=nil {
        if err==soda.ErrMobileDecode {return issue("sodaDecode")}
        if reason(err)=="network" {return issue("sodaTransfer")}
        return err
    }
    stat,err:=os.Lstat(tmp)
    if err!=nil || !stat.Mode().IsRegular() || stat.Size()!=r.Size || n!=r.Size || j.done.Load()!=r.Size {return issue("size")}
    if os.Link(tmp,path)!=nil{return issue("storage")}
    return nil
}
