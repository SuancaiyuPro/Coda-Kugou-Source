// SPDX-License-Identifier: GPL-3.0-only
package probe
import ("testing";"strings")
func TestMusicCoreAccounts(t *testing.T){
    for raw,state:=range map[string]string{
        "{}":"","null":"","bad":"","{\"code\":-412}":"","{\"code\":-101}":"invalid",
        `{"code":0,"data":{"isLogin":false}}`:"invalid",
        `{"code":0,"data":{"isLogin":true,"vipStatus":0}}`:"valid",
    } {if navReport(strings.NewReader(raw)).State!=state {t.Fatal(raw)}}
    for _,key:=range []string{"qm_keyst","qqmusic_key"} {
        if !RestoreAccount("qqmusic",`{"uin":"12345","`+key+`":"test-only"}`){t.Fatal(key)}
        if RestoreAccount("qqmusic",`{"uin":"12345","qm_keyst":"bad;other=x"}`){t.Fatal("unsafe")}
        Logout("qqmusic")
    }
}
