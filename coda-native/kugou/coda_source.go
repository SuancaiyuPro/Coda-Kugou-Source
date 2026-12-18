// SPDX-License-Identifier: GPL-3.0-only
package kugou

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
