// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "context"
    "testing"
    "time"
    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/kugou"
)

func TestMusicCoreRegression(t *testing.T){
    for _,msg:=range []string{"token已过期","未登录","Invalid token"}{
        if !kugou.CodaExpired(0,msg)||kugou.CodaExpired(1,msg){t.Fatal("explicit rejection")}
    }
    for _,msg:=range []string{"","网络超时","权限不足","请完成验证"}{
        if kugou.CodaExpired(0,msg){t.Fatal("false expiry")}
    }
    past:=time.Now().Add(-time.Minute)
    if _,e:=checkLink(context.Background(),platform.DownloadInfo{ExpiresAt:&past},"https://example.org/test",100);reason(e)!="expired"{t.Fatal("expired link accepted")}
    ctx,cancel:=context.WithCancel(context.Background())
    old:=&job{cancel:cancel}
    old.state.Store("running")
    const key="test-cancel-and-retry"
    jobs.Store(key,old)
    defer jobs.Delete(key)
    ReleaseTransfer(key)
    if ctx.Err()==nil{t.Fatal("worker still active")}
    next:=&job{}
    if _,exists:=jobs.LoadOrStore(key,next);exists{t.Fatal("retry busy")}
    if jobs.CompareAndDelete(key,old){t.Fatal("old cleanup removed retry")}

    const name="qqmusic"
    const first=`{"uin":"10001","qm_keyst":"fixture1"}`
    const second=`{"uin":"10002","qm_keyst":"fixture2"}`
    if !RestoreAccount(name,first){t.Fatal("setup")}
    defer Logout(name)
    version:=SessionVersion(name)
    if PrepareAccount(name,"{}")!=""{t.Fatal("invalid account staged")}
    h:=PrepareAccount(name,second)
    if h==""{t.Fatal("prepare")}
    FinishAccount(h,false)
    FinishAccount(h,true)
    if SessionVersion(name)!=version{t.Fatal("failed save changed account")}
    h=PrepareAccount(name,second)
    FinishAccount(h,true)
    FinishAccount(h,true)
    if SessionVersion(name)!=version+1{t.Fatal("commit must activate exactly once")}
}
