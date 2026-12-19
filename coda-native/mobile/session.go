// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "encoding/json"
    "io"
    "net/http"
    "strconv"
    "strings"
    "time"
    "github.com/liuran001/MusicBot-Go/plugins/kugou"
)

func qqCookie(d map[string]string) string {
    id,err:=strconv.ParseUint(d["uin"],10,64)
    if err!=nil || id==0 {return ""}
    for _,key:=range []string{"qqmusic_key","qm_keyst"} {
        if v:=d[key];v!="" {
            c:=http.Cookie{Name:key,Value:v}
            if len(v)>8192 || c.Valid()!=nil || strings.ContainsAny(v,", "){return ""}
            return "uin="+d["uin"]+"; "+c.String()
        }
    }
    return ""
}

type sessionReport struct { State,Member string }

func navReport(r io.Reader) sessionReport {
    var v struct{ Code *int; Data struct{ IsLogin *bool; VipStatus *int } }
    if json.NewDecoder(r).Decode(&v)!=nil || v.Code==nil {return sessionReport{}}
    if *v.Code == -101 {return sessionReport{"invalid",""}}
    if *v.Code!=0 || v.Data.IsLogin==nil {return sessionReport{}}
    if !*v.Data.IsLogin {return sessionReport{"invalid",""}}
    result:=sessionReport{"valid",""}
    if s:=v.Data.VipStatus;s!=nil {
        if *s==1 {result.Member="大会员"} else if *s==0 {result.Member="非会员"}
    }
    return result
}

func checkNav(ctx context.Context, cookie string) sessionReport {
    req,_:=http.NewRequestWithContext(ctx,"GET","https://api.bilibili.com/x/web-interface/nav",nil)
    req.Header.Set("Cookie",cookie)
    c,err:=req.Cookie("SESSDATA")
    if err!=nil || c.Value=="" {return sessionReport{}}
    req.Header.Del("Cookie")
    req.AddCookie(c)
    client:=http.Client{CheckRedirect:func(*http.Request,[]*http.Request)error{return http.ErrUseLastResponse}}
    resp,err:=client.Do(req)
    if err!=nil {return sessionReport{}}
    defer resp.Body.Close()
    if resp.StatusCode!=200 {return sessionReport{}}
    return navReport(io.LimitReader(resp.Body,256<<10))
}

// CheckSession never replaces the active download client.
func CheckSession(name,raw string)(out string){
    defer func(){if recover()!=nil {out=""}}()
    var d map[string]string
    if len(raw)>65536 || json.Unmarshal([]byte(raw),&d)!=nil || !credentialsOK(name,d){return ""}
    ctx,cancel:=context.WithTimeout(context.Background(),12*time.Second)
    defer cancel()
    var report sessionReport
    switch name {
    case "bilibili":report=checkNav(ctx,d["cookie"])
    case "kugou":
        if ok,member:=kugou.CodaCheck(ctx,silent{},d);ok {report=sessionReport{"valid",member}}
    }
    b,_:=json.Marshal(report)
    return string(b)
}
