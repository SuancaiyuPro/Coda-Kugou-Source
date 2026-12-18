// SPDX-License-Identifier: GPL-3.0-only
// Package probe is the small, string-only Objective-C boundary for MusicCore.
package probe

import (
    "context"
    "encoding/json"
    "runtime"
    "strings"
    "sync"
    "time"

    "github.com/liuran001/MusicBot-Go/bot"
    "github.com/liuran001/MusicBot-Go/bot/platform"
    "github.com/liuran001/MusicBot-Go/plugins/bilibili"
    "github.com/liuran001/MusicBot-Go/plugins/kugou"
    "github.com/liuran001/MusicBot-Go/plugins/kuwo"
    "github.com/liuran001/MusicBot-Go/plugins/netease"
    "github.com/liuran001/MusicBot-Go/plugins/qqmusic"
    "github.com/liuran001/MusicBot-Go/plugins/soda"
)

type silent struct{}

func (silent) Debug(string, ...any) {}
func (silent) Info(string, ...any) {}
func (silent) Warn(string, ...any) {}
func (silent) Error(string, ...any) {}
func (s silent) With(...any) bot.Logger { return s }

type adapter interface {
    platform.Platform
    MatchURL(string) (string, bool)
}

type sample struct {
    p adapter
    name, link, id string
}

// Keep the same six anonymous clients across calls. No refresh worker or bot.
var sources = sync.OnceValue(func() []sample {
    l := silent{}
    return []sample{
        {netease.NewPlatform(netease.New("", false, l), false), "netease", "https://music.163.com/song?id=186554", "186554"},
        {qqmusic.NewPlatform(qqmusic.NewClient("", 10*time.Second, l, false, 0, nil)), "qqmusic", "https://y.qq.com/n/ryqq/songDetail/0039MnYb0qxYhV", "0039MnYb0qxYhV"},
        {kugou.NewPlatform(kugou.NewClient("", l)), "kugou", "https://www.kugou.com/song/#hash=1234567890ABCDEF1234567890ABCDEF", "1234567890abcdef1234567890abcdef"},
        {kuwo.NewPlatform(kuwo.NewClient(10*time.Second, l)), "kuwo", "https://www.kuwo.cn/play_detail/228908", "228908"},
        {soda.NewPlatform(soda.NewClient("", 10*time.Second, l)), "soda", "https://www.qishui.com/track/7058230146797189144", "7058230146797189144"},
        {bilibili.NewPlatform(bilibili.New(l, "", "", false, 0, nil), 1), "bilibili", "https://www.bilibili.com/video/BV1GJ411x7h7", "BV1GJ411x7h7"},
    }
})

type check struct {
    Name string
    ID string
    Passed bool
}
type report struct {
    Echo, System, CPU, Compiler string
    Checks []check
}

func encode(v any) string {
    b, err := json.Marshal(v)
    if err != nil {
        return "{}"
    }
    return string(b)
}

// Check makes no network requests. It exercises each real adapter, including
// its rejection of a non-song, and echoes a Swift-generated input.
func Check(input string) (out string) {
    defer func() { if recover() != nil { out = "{}" } }()
    r := report{Echo: input, System: runtime.GOOS, CPU: runtime.GOARCH, Compiler: runtime.Version()}
    for _, s := range sources() {
        id, ok := s.p.MatchURL(s.link)
        _, bad := s.p.MatchURL("https://example.invalid/invalid")
        pass := ok && !bad && id == s.id && s.p.Name() == s.name && s.p.SupportsSearch()
        r.Checks = append(r.Checks, check{s.name, id, pass})
    }
    return encode(r)
}

type song struct { ID, Title, Artist, Album string; Seconds int64 }
type results struct { Status string; Songs []song }

// Search is opt-in, contacts just the selected provider, and only returns metadata.
// Do not export network errors or upstream account data to the UI.
func Search(name, keyword string) (out string) {
    defer func() { if recover() != nil { out = encode(results{Status:"adapter"}) } }()
    keyword = strings.TrimSpace(keyword)
    if keyword == "" || len([]rune(keyword)) > 80 { return encode(results{Status:"input"}) }
    for _, s := range sources() {
        if s.name != name { continue }
        ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
        defer cancel()
        tracks, err := s.p.Search(ctx, keyword, 5)
        if ctx.Err() != nil { return encode(results{Status:"timeout"}) }
        if err != nil {
            if name=="soda" && reason(err)=="network" {return encode(results{Status:"sodaSearch"})}
            return encode(results{Status:reason(err)})
        }
        res := results{Status:"ok", Songs:[]song{}}
        for _, t := range tracks {
            if strings.TrimSpace(t.Title) == "" || strings.TrimSpace(t.ID)=="" { continue }
            var names []string
            for _, a := range t.Artists {
                if a.Name != "" { names = append(names, a.Name) }
            }
            album := ""
            if t.Album != nil { album = t.Album.Title }
            res.Songs = append(res.Songs, song{t.ID, t.Title, strings.Join(names, " / "), album, int64(t.Duration/time.Second)})
            if len(res.Songs) == 5 { break }
        }
        return encode(res)
    }
    return encode(results{Status:"input"})
}
