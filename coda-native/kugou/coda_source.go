// SPDX-License-Identifier: GPL-3.0-only
package kugou

import "context"
import "fmt"
import "errors"
import "strings"
import "github.com/liuran001/MusicBot-Go/bot"

// NewCodaSource reuses the concept client's sign-in and session format.
func NewCodaSource(l bot.Logger, saved map[string]string, persist func(map[string]string) error) *KugouPlatform {
	state := loadConceptSessionFromConfig(
		func(_, key string) string { return saved[key] },
		func(_, _ string) bool { return false },
		func(_, _ string) int { return 0 },
	)
	client := NewClient("", l)
	manager := NewConceptSessionManager(l, persist, state)
    manager.SetHTTPClient(client.apiHTTPClient)
    client.AttachConcept(manager)
	return NewPlatform(client)
}

var errCodaExpired = errors.New("account expired")

// Classify only explicit session rejection. A permission denial, generic
// error, network failure or an unavailable VIP endpoint is not a logout.
func CodaExpired(status int, message string) bool {
    if status==1 {return false}
    switch strings.ToLower(strings.TrimSpace(message)) {
    case "token expired","invalid token","token invalid","token已过期","token过期","token失效","token无效","登录已过期","登录过期","登录失效","登录已失效","未登录","请重新登录","登录状态已失效":
        return true
    }
    return false
}

func CodaCheck(ctx context.Context, l bot.Logger, saved map[string]string) (string,string) {
    p:=NewCodaSource(l,saved,nil)
    user,vip,err:=p.client.Concept().FetchAccountStatus(ctx)
    if errors.Is(err,errCodaExpired){return "invalid",""}
    if err!=nil || user==nil || user.Nickname=="" {return "",""}
    if vip!=nil {
        switch fmt.Sprint(vip.Raw["vip_type"]) {
        case "0":return "valid","非会员"
        case "1","2","3","4","5","6":return "valid","VIP会员"
        }
    }
    return "valid",""
}
