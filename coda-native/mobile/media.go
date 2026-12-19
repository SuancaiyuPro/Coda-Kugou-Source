// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "bytes"
    "context"
    "crypto/rand"
    "crypto/sha256"
    "encoding/hex"
    "errors"
    "fmt"
    "io"
    "net"
    "net/http"
    "net/url"
    "strings"
    "sync"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/netease"
)

const sampleSize int64 = 32 * 1024
const limitSize int64 = 600 * 1024 * 1024

type issue string
func (i issue) Error() string { return string(i) }
func reason(err error) string {
    var message issue
    var verify *platform.VerificationRequiredError
    var ne net.Error
    switch {
    case err == nil: return "ok"
    case errors.As(err, &message): return string(message)
    case errors.Is(err,context.Canceled): return "canceled"
    case errors.Is(err,context.DeadlineExceeded): return "timeout"
    case errors.As(err,&verify): return "verify"
    case errors.Is(err,platform.ErrAuthRequired): return "auth"
    case errors.Is(err,platform.ErrIncompleteAudio): return "preview"
    case errors.Is(err,platform.ErrRateLimited): return "limit"
    case errors.Is(err,platform.ErrUnavailable): return "unavailable"
    case errors.Is(err,platform.ErrNotFound): return "missing"
    case errors.Is(err,platform.ErrUnsupported): return "unsupported"
    case errors.As(err,&ne) && ne.Timeout(): return "timeout"
    default: return "network"
    }
}

// An offer never exposes CDN URLs, headers, cookies or credentials to Swift.
type offer struct {
    Status, Ticket, Prefix, Format, Quality string
    Size, Seconds int64
    Rate, Bits, Kbps int
    DownloadOnly bool
}
type resolved struct {
    offer
    info platform.DownloadInfo
    link string
    expires time.Time
    sodaMedia bool
    sodaAuth string
    prefixBytes int
}
var cache = struct {
    sync.Mutex
    items map[string]*resolved
}{items:make(map[string]*resolved)}

func publish(r *resolved) offer {
    cache.Lock()
    defer cache.Unlock()
    now := time.Now()
    oldest := ""
    for k,v:=range cache.items {
        if !v.expires.After(now) { delete(cache.items,k); continue }
        if oldest=="" || v.expires.Before(cache.items[oldest].expires) { oldest=k }
    }
    if len(cache.items)>=96 { delete(cache.items,oldest) }
    var raw [16]byte
    rand.Read(raw[:])
    r.Ticket=hex.EncodeToString(raw[:])
    cache.items[r.Ticket]=r
    return r.offer
}

func hashHead(b []byte) string {
    sum:=sha256.Sum256(b)
    return hex.EncodeToString(sum[:12])
}

// Classify the actual container rather than inferring it from a URL suffix.
func describe(b []byte, size, duration int64, info platform.DownloadInfo) (offer,error) {
    o:=offer{Status:"ok",Prefix:hashHead(b), Size:size, Seconds:duration}
    if len(b)<16 { return o,issue("format") }
    if size>0 && duration>0 { o.Kbps=int((size*8+duration*500)/(duration*1000)) }
    if o.Kbps==0 && info.Bitrate>0 { o.Kbps=info.Bitrate; if o.Kbps>10000 { o.Kbps/=1000 } }
    switch {
    case bytes.HasPrefix(b,[]byte("fLaC")):
        o.Format="flac"; o.Quality="lossless"
        if len(b)>=42 && b[4]&127==0 {
            o.Rate=int(b[18])<<12 | int(b[19])<<4 | int(b[20])>>4
            o.Bits=((int(b[20])&1)<<4 | int(b[21])>>4)+1
            if o.Bits>=24 && o.Rate>=44100 { o.Quality="hires" }
        }
    case string(b[4:8])=="ftyp" || string(b[4:8])=="styp":
        if bytes.Contains(b,[]byte("sinf")) && (bytes.Contains(b,[]byte("enca")) || bytes.Contains(b,[]byte("tenc"))) { return o,issue("protected") }
        o.Format="m4a"
    case bytes.HasPrefix(b,[]byte("RIFF")) && string(b[8:12])=="WAVE": o.Format="wav"
    case bytes.HasPrefix(b,[]byte("ID3")): o.Format="mp3"
    case b[0]==0xff && b[1]&0xf6==0xf0: o.Format="aac"
    case b[0]==0xff && b[1]&0xe0==0xe0 && b[1]&6!=0: o.Format="mp3"
    default: return o,issue("format")
    }
    if o.Quality=="" {
        o.Quality="standard"
        if o.Kbps>=224 { o.Quality="high" }
    }
    return o,nil
}

func webURL(raw string) (*url.URL,error) {
    u,err:=url.Parse(strings.TrimSpace(raw))
    if err!=nil || u.Hostname()=="" || u.User!=nil || u.Fragment!="" || (u.Scheme!="https" && u.Scheme!="http") || (u.Port()!="" && u.Port()!="443") { return nil,issue("link") }
    u.Scheme="https"
    return u,nil
}

// Only public, encrypted CDN connections. Validate the address used by the dialer.
func publicDial(ctx context.Context, network,addr string)(net.Conn,error){
    host,port,err:=net.SplitHostPort(addr)
    if err!=nil || port!="443" {return nil,issue("link")}
    ips,err:=net.DefaultResolver.LookupIPAddr(ctx,host)
    if err!=nil{return nil,err}
    d:=net.Dialer{Timeout:6*time.Second}
    var last error=issue("link")
    for _,a:=range ips {
        ip:=a.IP
        if !ip.IsGlobalUnicast() || ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast() { continue }
        c,e:=d.DialContext(ctx,network,net.JoinHostPort(ip.String(),port))
        if e==nil{return c,nil}
        last=e
    }
    return nil,last
}
var cdn http.RoundTripper=&http.Transport{DialContext:publicDial,ForceAttemptHTTP2:true,DisableCompression:true,
    IdleConnTimeout:30*time.Second,ResponseHeaderTimeout:14*time.Second,TLSHandshakeTimeout:8*time.Second,MaxIdleConns:12}

func request(ctx context.Context,info platform.DownloadInfo,link string,from,to int64)(*http.Response,error) {
    u,e:=webURL(link)
    if e!=nil{return nil,e}
    valid:=func(dest *url.URL) error {
        if _,err:=webURL(dest.String());err!=nil || dest.Scheme!="https" { return issue("link") }
        if info.ValidateURL!=nil && info.ValidateURL(dest.String())!=nil {return issue("link")}
        return nil
    }
    if e=valid(u);e!=nil{return nil,e}
    req,e:=http.NewRequestWithContext(ctx,"GET",u.String(),nil)
    if e!=nil{return nil,issue("link")}
    for k,v:=range info.Headers {
        switch strings.ToLower(k){
        case "user-agent","referer","origin","accept": req.Header.Set(k,v)
        }
    }
    req.Header.Set("Accept-Encoding","identity")
    if to>=from {req.Header.Set("Range",fmt.Sprintf("bytes=%d-%d",from,to))}
    client:=http.Client{Transport:cdn,CheckRedirect:func(q *http.Request,via []*http.Request)error{
        if len(via)>5{return issue("link")}
        return valid(q.URL)
    }}
    resp,e:=client.Do(req)
    if e!=nil{return nil,e}
    if resp.StatusCode!=http.StatusOK && resp.StatusCode!=http.StatusPartialContent {
        resp.Body.Close()
        return nil,issue(fmt.Sprintf("http%d",resp.StatusCode))
    }
    return resp,nil
}

func bounds(resp *http.Response, offset, last int64)(total,n int64,err error) {
    if resp.StatusCode==200 {
        if offset!=0{return 0,0,issue("range")}
        return resp.ContentLength,resp.ContentLength,nil
    }
    var a,b int64
    h:=resp.Header.Get("Content-Range")
    _,e:=fmt.Sscanf(h,"bytes %d-%d/%d",&a,&b,&total)
    if e!=nil || a!=offset || b<a || b>=total || (last>=0 && b>last) || (resp.ContentLength>=0 && b-a+1!=resp.ContentLength) {return 0,0,issue("range")}
    return total,b-a+1,nil
}

func checkLink(ctx context.Context,info platform.DownloadInfo,raw string,duration int64)(*resolved,error){
    return inspectMedia(ctx,info,raw,duration,false)
}

// Allocate the bounded prefix once. For chunked bodies only, a clean
// end of stream before the probe limit is a valid short sample.
func probePrefix(body io.Reader,count,limit int64)([]byte,error){
    if limit<1 || limit>512*1024 {return nil,issue("size")}
    if count>=0 {limit=min(limit,count)}
    buf:=make([]byte,limit)
    n:=0
    for n<len(buf) {
        part,err:=body.Read(buf[n:])
        n+=part
        if err==io.EOF && (count<0 || n==len(buf)) {break}
        if err!=nil || part==0 {return nil,issue("size")}
    }
    if n==0 {return nil,issue("size")}
    return buf[:n],nil
}

func inspectMedia(ctx context.Context,info platform.DownloadInfo,raw string,duration int64,soda bool)(*resolved,error){
    if info.ExpiresAt!=nil && !info.ExpiresAt.After(time.Now()){return nil,issue("expired")}
    end:=sampleSize-1
    if soda {end=512*1024-1}
    if info.MaxChunkSize>0 && info.MaxChunkSize<=end {end=info.MaxChunkSize-1}
    resp,err:=request(ctx,info,raw,0,end)
    if err!=nil {return nil,err}
    defer resp.Body.Close()
    size,count,err:=bounds(resp,0,end)
    if err!=nil {return nil,err}
    if size>limitSize || info.Size>limitSize{return nil,issue("large")}
    if size>0 && info.Size>0 && (size<info.Size || (!info.SizeIsAdvisory && size!=info.Size)) {return nil,issue("size")}
    if size<1 { size=info.Size }
    if size<0 {size=0}
    if size>0 && duration>40 && size*8/duration<18000 {return nil,issue("preview")}
    header,err:=probePrefix(resp.Body,count,end+1)
    if err!=nil {return nil,err}
    if soda {
        meta,err:=sodaMetadata(ctx,header,size,info,raw)
        if err!=nil {return nil,err}
        return sodaOffer(header,meta,size,duration,info,raw)
    }
    o,err:=describe(header,size,duration,info)
    if err!=nil{return nil,err}
    exp:=time.Now().Add(12*time.Minute)
    if info.ExpiresAt!=nil && info.ExpiresAt.Before(exp) {exp=*info.ExpiresAt}
    if !exp.After(time.Now()){return nil,issue("expired")}
    return &resolved{offer:o,info:info,link:raw,expires:exp,prefixBytes:len(header)},nil
}

// The Kuwo adapter returns the validated output length. The CDN response
// can have trailing bytes that its dedicated FLAC downloader removes.
func checkKuwoFLAC(ctx context.Context, info platform.DownloadInfo, raw string, seconds int64) (*resolved,error) {
    if raw!=info.URL || info.Size<42 || info.Size>limitSize {return nil,issue("size")}
    if info.ExpiresAt!=nil && !info.ExpiresAt.After(time.Now()) {return nil,issue("expired")}
    resp,err:=request(ctx,info,raw,0,41)
    if err!=nil{return nil,err}
    defer resp.Body.Close()
    size,_,err:=bounds(resp,0,41)
    if err!=nil{return nil,err}
    if size<info.Size || size>limitSize {return nil,issue("size")}
    head:=make([]byte,42)
    if _,err=io.ReadFull(resp.Body,head);err!=nil{return nil,issue("size")}
    o,err:=describe(head,info.Size,seconds,info)
    if err!=nil || o.Format!="flac" || o.Bits==0 || o.Rate==0 {return nil,issue("format")}
    o.DownloadOnly=true
    exp:=time.Now().Add(10*time.Minute)
    if info.ExpiresAt!=nil && info.ExpiresAt.Before(exp) {exp=*info.ExpiresAt}
    if !exp.After(time.Now()){return nil,issue("expired")}
    return &resolved{offer:o,info:info,link:raw,expires:exp,prefixBytes:len(head)},nil
}

// Inspect requests one quality and reports only the actual reachable offer.
func Inspect(name,id,level string,seconds int64) string {
    return inspect(name,id,level,seconds,false)
}

func InspectDownload(name,id,level string,seconds int64) string {
    return inspect(name,id,level,seconds,true)
}

func inspect(name,id,level string,seconds int64,download bool)(out string){
    defer func(){ if recover()!=nil{out=encode(offer{Status:"adapter"})} }()
    fail:=func(e string) string{return encode(offer{Status:e})}
    q,err:=platform.ParseQuality(level)
    if err!=nil || q==platform.QualityAtmos || id=="" || len(id)>512 {return fail("input")}
    for _,s:=range sources(){
        if s.name!=name {continue}
        ctx,cancel:=context.WithTimeout(context.Background(),20*time.Second)
        defer cancel()
        if seconds<=0 {
            t,e:=s.p.GetTrack(ctx,id)
            if e!=nil{return fail(reason(e))}
            if t!=nil{seconds=int64(t.Duration/time.Second)}
        }
        if seconds<=0 || seconds>24*3600{return fail("duration")}
        resolve:=s.p.GetDownloadInfo
        if n,ok:=s.p.(*netease.NeteasePlatform); ok && download && q==platform.QualityHigh {
            resolve=n.GetCodaDownloadInfo
        }
        info,e:=resolve(ctx,id,q)
        if e!=nil {
            if name=="soda" && reason(e)=="network" {
                if strings.Contains(e.Error(),"play infos") {return fail("sodaPlayer")}
                if strings.Contains(e.Error(),"player info url missing") {return fail("sodaURL")}
                return fail("sodaInfo")
            }
            return fail(reason(e))
        }
        if info==nil || info.URL=="" {return fail("unavailable")}

        seen:=map[string]bool{}
        var why="link"
        for _,raw:=range append([]string{info.URL},info.CandidateURLs...){
            if seen[raw] || raw=="" {continue}
            if len(seen)>=3 {break}
            seen[raw]=true
            var res *resolved
            var e error
            if name=="soda" && info.Downloader!=nil {
                res,e=inspectMedia(ctx,*info,raw,seconds,true)
            } else if info.Downloader != nil {
                if name != "kuwo" || !strings.EqualFold(info.Format, "flac") { return fail("protected") }
                res,e=checkKuwoFLAC(ctx,*info,raw,seconds)
            } else {
                res,e=checkLink(ctx,*info,raw,seconds)
            }
            if e==nil{return encode(publish(res))}
            why=reason(e)
            if ctx.Err()!=nil || why=="http429" {break}
        }
        if name=="soda" && why=="network" {return fail("sodaProbe")}
        return fail(why)
    }
    return fail("input")
}
