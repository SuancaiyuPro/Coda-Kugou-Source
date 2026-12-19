// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "crypto/rand"
    "encoding/base64"
    "encoding/hex"
    "encoding/json"
    "strings"
    "sync"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/bilibili"
    "github.com/liuran001/MusicBot-Go/plugins/kugou"
    "github.com/liuran001/MusicBot-Go/plugins/soda"
    "github.com/liuran001/MusicBot-Go/plugins/netease"
    "github.com/liuran001/MusicBot-Go/plugins/qqmusic"
)

// Sign-ins use isolated clients. Only a confirmed session committed by the
// native keychain owner can change the clients used by Search and Inspect.
var active = struct {
    sync.RWMutex
    clients map[string]adapter
    epochs map[string]int64
}{clients:map[string]adapter{},epochs:map[string]int64{}}

func sources() []sample {
    list := append([]sample(nil),guestSources()...)
    active.RLock()
    defer active.RUnlock()
    for i,v := range list {
        if client := active.clients[v.name]; client!=nil { list[i].p=client }
    }
    return list
}

func SessionVersion(name string) int64 {
    active.RLock()
    defer active.RUnlock()
    return active.epochs[name]
}

func credentialsOK(name string,d map[string]string)bool{
    switch name {
    case "qqmusic":return qqCookie(d)!=""
    case "soda":return validSodaSession(d["sessionid"])
    case "netease":return d["music_u"]!=""
    case "kugou":return d["concept_token"]!="" && d["concept_user_id"]!=""
    case "bilibili":return strings.Contains(d["cookie"],"SESSDATA=")
    }
    return false
}

func makeClient(name string,d map[string]string,save func(map[string]string)error) adapter {
    l:=silent{}
    switch name {
    case "qqmusic":
        cookie:=qqCookie(d)
        if cookie==""{return nil}
        return qqmusic.NewPlatform(qqmusic.NewClient(cookie,10*time.Second,l,false,0,nil))
    case "soda":
        if !credentialsOK(name,d){return nil}
        return soda.NewPlatform(soda.NewClient("sessionid="+d["sessionid"],10*time.Second,l))
    case "kugou":return kugou.NewCodaSource(l,d,save)
    case "netease":
        c:=netease.New(d["music_u"],false,l,save)
        if d["cookie"]!="" { if err:=c.SetCookieString(d["cookie"]);err!=nil{return nil} }
        if d!=nil && (strings.TrimSpace(d["music_u"])=="" || c.CookieMap()["MUSIC_U"]!=d["music_u"]) {return nil}
        return netease.NewPlatform(c,false)
    case "bilibili":return bilibili.NewPlatform(bilibili.New(l,d["cookie"],d["refresh_token"],false,0,save),1)
    }
    return nil
}

func activate(name string,p adapter){
    active.Lock()
    defer active.Unlock()
    if p==nil {delete(active.clients,name)} else {active.clients[name]=p}
    active.epochs[name]++
    cache.Lock()
    for k,r:=range cache.items{if r.owner==name {delete(cache.items,k);Cancel(k)}}
    cache.Unlock()
}

// Swift serializes prepare, Keychain write and commit on the main actor.
type pendingAccount struct { name string; client adapter }
var pendingAccounts sync.Map

func PrepareAccount(name,raw string)(handle string){
    defer func(){if recover()!=nil {handle=""}}()
    var d map[string]string
    if len(raw)>65536||json.Unmarshal([]byte(raw),&d)!=nil||!credentialsOK(name,d){return ""}
    p:=makeClient(name,d,nil)
    if p==nil{return ""}
    var id [16]byte
    if _,err:=rand.Read(id[:]);err!=nil{return ""}
    handle=hex.EncodeToString(id[:])
    pendingAccounts.Store(handle,pendingAccount{name,p})
    return handle
}
func FinishAccount(handle string,commit bool){
    if v,ok:=pendingAccounts.LoadAndDelete(handle);ok && commit {
        item:=v.(pendingAccount)
        activate(item.name,item.client)
    }
}

func RestoreAccount(name,raw string)(ok bool){
    defer func(){if recover()!=nil {ok=false}}()
    var d map[string]string
    if len(raw)>65536||json.Unmarshal([]byte(raw),&d)!=nil||!credentialsOK(name,d){return false}
    p:=makeClient(name,d,nil)
    if p==nil{return false}
    activate(name,p)
    return true
}
func Logout(name string){activate(name,nil)}

type login struct {
    sync.Mutex
    name,state string
    saved map[string]string
    stop context.CancelFunc
}
var scans sync.Map

func (a *login) save(fields map[string]string) error {
    a.Lock();defer a.Unlock()
    if a.state=="cancelled" {return context.Canceled}
    for k,v:=range fields {
        if !strings.HasPrefix(k,"concept_qr_") && v!="" {a.saved[k]=v}
    }
    return nil
}

func (a *login) update(u platform.QRLoginUpdate,err error) {
    a.Lock();defer a.Unlock()
    if a.state!="pending" && a.state!="scanned" {return}
    switch {
    case err!=nil:a.state=reason(err)
    case u.Final && u.State=="success" && credentialsOK(a.name,a.saved):a.state="success"
    case u.Final && u.State=="expired":a.state="expired"
    case u.Final:a.state="failed"
    case u.State=="scanned":a.state="scanned"
    }
}

// This record contains only a short-lived QR challenge. No account, platform
// response text, or login credentials are returned through the UI state API.
type challenge struct{ State, Handle, Image, Text string }
func LoginOpen(name string)(result string){
    result=encode(challenge{State:"failed"})
    if name=="netease" {return encode(challenge{State:"webOnly"})}
    var kept bool
    ctx,stop:=context.WithTimeout(context.Background(),3*time.Minute)
    defer func(){ if !kept {stop()};if recover()!=nil {result=encode(challenge{State:"adapter"})} }()
    a:=&login{name:name,state:"pending",saved:map[string]string{},stop:stop}
    p,ok:=makeClient(name,nil,a.save).(platform.QRLoginProvider)
    if !ok{return}
    open,cancel:=context.WithTimeout(ctx,20*time.Second)
    defer cancel()
    s,err:=p.StartQRLogin(open)
    if err!=nil{return encode(challenge{State:reason(err)})}
    if s==nil||s.Poll==nil {return}
    var id [16]byte
    rand.Read(id[:])
    h:=hex.EncodeToString(id[:])
    qr:=challenge{State:"pending",Handle:h,Text:s.Image.URL}
    if len(s.Image.PNG)>0{qr.Image=base64.StdEncoding.EncodeToString(s.Image.PNG)} else {
        qr.Image=s.Image.Base64
        if i:=strings.IndexByte(qr.Image,',');i>=0 {qr.Image=qr.Image[i+1:]}
    }
    if qr.Image==""&&qr.Text=="" {return}
    scans.Store(h,a)
    kept=true
    time.AfterFunc(4*time.Minute,func(){LoginClose(h)})
    go func(){
        defer stop()
        defer func(){
            if recover()!=nil {a.update(platform.QRLoginUpdate{},issue("adapter"))}
            a.update(platform.QRLoginUpdate{},issue("expired"))
        }()
        ttl:=s.Timeout
        if ttl<=0||ttl>3*time.Minute {ttl=3*time.Minute}
        poll,done:=context.WithTimeout(ctx,ttl)
        defer done()
        s.Poll(poll,a.update)
    }()
    return encode(qr)
}

func LoginState(handle string)string{
    if v,ok:=scans.Load(handle);ok{
        a:=v.(*login);a.Lock();defer a.Unlock()
        return a.state
    }
    return "expired"
}

// Called only by the keychain owner. Never used in diagnostics or in a plugin.
func LoginSecret(handle,name string)string{
    if v,ok:=scans.Load(handle);ok{
        a:=v.(*login);a.Lock();defer a.Unlock()
        if a.name==name && a.state=="success"{return encode(a.saved)}
    }
    return ""
}
func LoginClose(handle string) {
    if v,ok:=scans.LoadAndDelete(handle);ok {
        a:=v.(*login);a.Lock();a.state="cancelled";a.saved=nil;a.Unlock()
        a.stop()
    }
}

// Only a validated, unexpired HTTPS media URL may reach Coda's native player.
// Requests needing credentials or a custom transfer are not forwarded as-is.
func OfferAvailable(key string) bool {
    cache.Lock()
    defer cache.Unlock()
    r:=cache.items[key]
    return r!=nil && r.expires.After(time.Now())
}
func Stream(key string)string{
    cache.Lock()
    defer cache.Unlock()
    r:=cache.items[key]
    if r==nil||r.DownloadOnly||!r.expires.After(time.Now()){return ""}
    u,e:=webURL(r.link)
    if e!=nil{return ""}
    return u.String()
}

// StreamHeaders returns the public playback headers for a validated address.
// It never bridges account headers, and an unrelated URL gets no entry.
func StreamHeaders(address string) string {
    cache.Lock()
    defer cache.Unlock()
    for _, r := range cache.items {
        if r.DownloadOnly || !r.expires.After(time.Now()) { continue }
        u, err := webURL(r.link)
        if err != nil || u.String() != address { continue }
        headers := make(map[string]string)
        for name, value := range r.info.Headers {
            switch strings.ToLower(name) {
            case "user-agent", "referer", "origin", "accept":
                headers[name] = value
            }
        }
        return encode(headers)
    }
    return "{}"
}

// BackgroundPlan is only for direct, already probed public media. The
// system downloader cannot enforce adapter callbacks or chunk boundaries.
func BackgroundPlan(key, address string) string {
    cache.Lock()
    defer cache.Unlock()
    r:=cache.items[key]
    if r==nil || r.DownloadOnly || r.sodaMedia || r.info.Downloader!=nil ||
        r.info.ValidateURL!=nil || r.info.MaxChunkSize>0 || !r.expires.After(time.Now()) ||
        r.Size<1 || r.Size>limitSize || r.prefixBytes<16 || int64(r.prefixBytes)>sampleSize ||
        int64(r.prefixBytes)>r.Size || len(r.Prefix)!=24 {return ""}
    u,e:=webURL(r.link)
    if e!=nil || u.String()!=address {return ""}
    if _,e:=hex.DecodeString(r.Prefix);e!=nil{return ""}
    digest:=strings.ToLower(strings.TrimSpace(r.info.MD5))
    if len(digest)!=32 {digest=""}
    if _,e:=hex.DecodeString(digest);e!=nil{return ""}
    headers:=map[string]string{}
    for name,value:=range r.info.Headers {
        switch strings.ToLower(name) {
        case "user-agent","referer","origin","accept":
            if strings.ContainsAny(value,"\r\n"){return ""}
            headers[name]=value
        default: return ""
        }
    }
    return encode(struct{Digest string; Count int; Headers map[string]string}{digest,r.prefixBytes,headers})
}
