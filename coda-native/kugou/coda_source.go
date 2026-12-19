// SPDX-License-Identifier: GPL-3.0-only
package kugou

import "context"
import "fmt"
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

func CodaCheck(ctx context.Context, l bot.Logger, saved map[string]string) (bool,string) {
    p:=NewCodaSource(l,saved,nil)
    user,vip,err:=p.client.Concept().FetchAccountStatus(ctx)
    if err!=nil || user==nil || user.Nickname=="" {return false,""}
    if vip!=nil {
        switch fmt.Sprint(vip.Raw["vip_type"]) {
        case "0":return true,"非会员"
        case "1","2","3","4","5","6":return true,"VIP会员"
        }
    }
    return true,""
}
