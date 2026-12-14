// SPDX-License-Identifier: GPL-3.0-only
package kugou

import (
	"context"
	"errors"
	"fmt"
	"math"
	"net/url"
	"strings"

	"github.com/liuran001/MusicBot-Go/bot/platform"
)

// NewCodaSource reuses the concept client's sign-in and session format.
func NewCodaSource(saved map[string]string, persist func(map[string]string) error) *KugouPlatform {
	state := loadConceptSessionFromConfig(
		func(_, key string) string { return saved[key] },
		func(_, _ string) bool { return false },
		func(_, _ string) int { return 0 },
	)
	client := NewClient("", nil)
	client.AttachConcept(NewConceptSessionManager(nil, persist, state))
	return NewPlatform(client)
}

// CodaAudioURL only uses the authenticated playback route. Account or device
// verification is reported to the owner. No encrypted-download route is tried.
func (k *KugouPlatform) CodaAudioURL(ctx context.Context, hash string, duration int, quality platform.Quality, validate func(context.Context, string, int) (string, error)) (string, error) {
	if !k.client.Concept().HasUsableSession() {
		return "", platform.NewAuthRequiredError("kugou")
	}
	song, err := k.client.GetTrack(ctx, hash)
	if err != nil {
		return "", fmt.Errorf("酷狗无法读取这首歌的资料")
	}
	if song.Duration <= 0 || !closeDuration(duration, song.Duration) {
		return "", fmt.Errorf("曲目时长不匹配，可能是另一个版本")
	}
	for _, plan := range buildDownloadPlans(song, quality) {
		if plan.Quality > quality {
			continue
		}
		audio, err := k.client.Concept().FetchSongURL(ctx, song, plan)
		if errors.Is(err, errConceptDeviceVerification) || errors.Is(err, platform.ErrAuthRequired) {
			return "", fmt.Errorf("酷狗需要重新登录或完成设备验证")
		}
		if err != nil || audio == nil {
			if ctx.Err() != nil {
				return "", ctx.Err()
			}
			continue
		}
		if audio.TimeLength <= 0 || !closeDuration(duration, normalizeGatewayDuration(int(audio.TimeLength))) {
			continue
		}
		for _, field := range []string{"is_free_part", "free_part"} {
			raw, exists := audio.Raw[field]
			value := strings.ToLower(strings.TrimSpace(fmt.Sprint(raw)))
			if exists && raw != nil && value != "" && value != "0" && value != "false" {
				audio.URL = nil
				break
			}
		}
		for _, rawURL := range audio.URL {
			address, err := url.Parse(strings.TrimSpace(rawURL))
			if err != nil || address.Scheme != "https" || address.User != nil || address.Fragment != "" {
				continue
			}
			format, err := validate(ctx, address.String(), duration)
			if err != nil || (format == "flac" && quality < platform.QualityLossless) {
				continue
			}
			return address.String(), nil
		}
	}
	return "", fmt.Errorf("酷狗没有返回可校验的完整 MP3 或 FLAC 音源")
}

func closeDuration(expected, actual int) bool {
	return expected > 0 && actual > 0 && math.Abs(float64(expected-actual)) <= math.Max(2, float64(expected)*0.02)
}
