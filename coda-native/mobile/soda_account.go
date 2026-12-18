// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "strings"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/soda"
)

func sodaCDN(raw string) error {
    u,e:=webURL(raw)
    if e!=nil || !strings.HasPrefix(raw,"https://") {return issue("link")}
    host:=strings.ToLower(u.Hostname())
    for _,suffix:=range []string{"douyin.com","qishui.com","douyinvod.com","bytedance.com","bytedance.net","bytecdn.cn","bytecdntp.com","snssdk.com","byted.org","bytevcloud.com"} {
        if host==suffix || strings.HasSuffix(host,"."+suffix) {return nil}
    }
    return issue("link")
}

// Only account-scoped, complete Qishui candidates from the installed plugin.
// The media client has no account cookies. The bot still owns the transfer.
func SodaAccountOffer(raw,auth string, fullMS, mediaMS, epoch int64)(out string){
    fail:=func(status string)string{return encode(offer{Status:status})}
    defer func(){if recover()!=nil{out=fail("adapter")}}()
    if len(raw)>16384 || len(auth)>8192 || sodaCDN(raw)!=nil{return fail("link")}
    if fullMS<1000 || fullMS>86400000 || mediaMS<=0 || mediaMS<fullMS-min(fullMS/20,3000) || mediaMS>fullMS+3000 {return fail("preview")}
    active.RLock()
    valid:=active.clients["soda"]!=nil && active.epochs["soda"]==epoch
    active.RUnlock()
    if !valid{return fail("expired")}
    client:=soda.NewClient("",10*time.Second,silent{})
    info:=platform.DownloadInfo{URL:raw,ValidateURL:sodaCDN,Downloader:client.DownloadAndDecrypt,
        Headers:map[string]string{"X-Soda-Play-Auth":auth}}
    ctx,cancel:=context.WithTimeout(context.Background(),16*time.Second)
    defer cancel()
    r,err:=inspectMedia(ctx,info,raw,fullMS/1000,true)
    if err!=nil{return fail(reason(err))}
    active.RLock()
    defer active.RUnlock()
    if active.epochs["soda"]!=epoch{return fail("expired")}
    r.info.Size=r.Size
    r.owner="soda"
    return encode(publish(r))
}
