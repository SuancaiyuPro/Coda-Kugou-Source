// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	_ "embed"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	_ "github.com/lib/pq"
	"github.com/liuran001/MusicBot-Go/bot/platform"
	"github.com/liuran001/MusicBot-Go/plugins/kugou"
	"github.com/skip2/go-qrcode"
)

//go:embed source.js
var sourceScript string

var hashPattern = regexp.MustCompile(`^[a-fA-F0-9]{32}$`)
var page = template.Must(template.New("admin").Parse(`<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Coda 酷狗音源</title>
<h1>Coda 酷狗音源</h1><p>{{.Status}}</p>
{{if .QR}}<p>用酷狗概念版扫描并确认，再刷新本页。</p><img width="256" height="256" alt="酷狗登录二维码" src="{{.QR}}">{{end}}
<p><a href="/source.js">下载 Coda 音源脚本</a></p>
<form method="post" action="/login"><button type="submit">生成酷狗登录二维码</button></form></html>`))

type bridge struct {
	kugou  *kugou.KugouPlatform
	origin string
	admin  string
	key    string
	login  sync.Mutex
	slots  chan struct{}
}

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

func run() error {
	admin, key := os.Getenv("CODA_ADMIN_KEY"), os.Getenv("CODA_SOURCE_KEY")
	origin := strings.TrimRight(os.Getenv("CODA_PUBLIC_ORIGIN"), "/")
	address, err := url.Parse(origin)
	if err != nil || address.Scheme != "https" || address.Host == "" || address.User != nil ||
		address.Path != "" || address.RawQuery != "" || address.Fragment != "" {
		return fmt.Errorf("set CODA_PUBLIC_ORIGIN to the service HTTPS origin")
	}
	if len(admin) < 24 || len(key) < 24 || admin == key {
		return fmt.Errorf("set two different random keys, CODA_ADMIN_KEY and CODA_SOURCE_KEY, each at least 24 characters")
	}
	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		return fmt.Errorf("set DATABASE_URL to the private PostgreSQL connection URL")
	}
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	if value, err := strconv.Atoi(port); err != nil || value < 1 || value > 65535 {
		return fmt.Errorf("invalid PORT")
	}
	db, err := sql.Open("postgres", dbURL)
	if err != nil {
		return fmt.Errorf("cannot open the PostgreSQL connection")
	}
	defer db.Close()
	db.SetMaxOpenConns(3)
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	saved, persist, err := sessionStore(ctx, db, admin)
	if err != nil {
		return err
	}
	b := &bridge{kugou.NewCodaSource(saved, persist), origin, admin, key, sync.Mutex{}, make(chan struct{}, 3)}
	defer b.kugou.Close()
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { io.WriteString(w, "ok\n") })
	mux.HandleFunc("GET /{$}", b.adminOnly(b.show))
	mux.HandleFunc("POST /login", b.adminOnly(b.startLogin))
	mux.HandleFunc("GET /source.js", b.adminOnly(b.script))
	mux.HandleFunc("POST /resolve", b.resolve)
	server := &http.Server{Addr: ":" + port, Handler: mux, ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 10 * time.Second, WriteTimeout: 23 * time.Second, IdleTimeout: 30 * time.Second,
		MaxHeaderBytes: 16 << 10}
	log.Printf("Coda bridge listening on port %s", port)
	return server.ListenAndServe()
}

func sessionStore(ctx context.Context, db *sql.DB, secret string) (map[string]string, func(map[string]string) error, error) {
	key := sha256.Sum256([]byte("coda-musicbot-session-v1\x00" + secret))
	block, _ := aes.NewCipher(key[:])
	seal, _ := cipher.NewGCM(block)
	if _, err := db.ExecContext(ctx, `CREATE TABLE IF NOT EXISTS coda_kugou_session (
		id integer PRIMARY KEY CHECK (id = 1), encrypted bytea NOT NULL
	)`); err != nil {
		return nil, nil, fmt.Errorf("cannot initialize PostgreSQL session table")
	}
	saved := make(map[string]string)
	var encrypted []byte
	switch err := db.QueryRowContext(ctx, "SELECT encrypted FROM coda_kugou_session WHERE id = 1").Scan(&encrypted); err {
	case nil:
		if len(encrypted) < seal.NonceSize() {
			return nil, nil, fmt.Errorf("stored session is truncated")
		}
		plain, openErr := seal.Open(nil, encrypted[:seal.NonceSize()], encrypted[seal.NonceSize():], nil)
		if openErr != nil || json.Unmarshal(plain, &saved) != nil {
			return nil, nil, fmt.Errorf("cannot reopen session with the current CODA_ADMIN_KEY")
		}
	case sql.ErrNoRows:
	default:
		return nil, nil, fmt.Errorf("cannot load the stored session")
	}
	persist := func(values map[string]string) error {
		plain, err := json.Marshal(values)
		if err != nil {
			return err
		}
		nonce := make([]byte, seal.NonceSize())
		if _, err := rand.Read(nonce); err != nil {
			return err
		}
		envelope := seal.Seal(nonce, nonce, plain, nil)
		ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
		defer cancel()
		_, err = db.ExecContext(ctx, `INSERT INTO coda_kugou_session (id, encrypted) VALUES (1, $1)
			ON CONFLICT (id) DO UPDATE SET encrypted = EXCLUDED.encrypted`, envelope)
		if err != nil {
			return fmt.Errorf("cannot save the Kugou session")
		}
		return nil
	}
	return saved, persist, nil
}

func private(w http.ResponseWriter) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
}

func (b *bridge) adminOnly(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		private(w)
		name, secret, ok := r.BasicAuth()
		if !ok || name != "admin" || subtle.ConstantTimeCompare([]byte(secret), []byte(b.admin)) != 1 {
			w.Header().Set("WWW-Authenticate", `Basic realm="Coda MusicBot", charset="UTF-8"`)
			http.Error(w, "需要管理员登录", http.StatusUnauthorized)
			return
		}
		next(w, r)
	}
}

func (b *bridge) render(w http.ResponseWriter, status string, qr []byte) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; img-src data:; form-action 'self'; frame-ancestors 'none'")
	var image template.URL
	if len(qr) > 0 {
		image = template.URL("data:image/png;base64," + base64.StdEncoding.EncodeToString(qr))
	}
	_ = page.Execute(w, struct {
		Status string
		QR     template.URL
	}{status, image})
}

func (b *bridge) show(w http.ResponseWriter, r *http.Request) {
	status, _ := b.kugou.AccountStatus(r.Context())
	message := "还未登录酷狗。请先生成二维码。"
	if status.LoggedIn {
		message = "本地已有酷狗登录会话。若下载提示登录失效，请重新扫码。"
	}
	b.render(w, message, nil)
}

func (b *bridge) startLogin(w http.ResponseWriter, r *http.Request) {
	if r.Header.Get("Origin") != b.origin {
		http.Error(w, "请从管理页发起登录", http.StatusForbidden)
		return
	}
	if !b.login.TryLock() {
		b.render(w, "已有二维码等待扫码。请完成扫码，或等待两分钟后重试。", nil)
		return
	}
	session, err := b.kugou.StartQRLogin(r.Context())
	if err != nil {
		b.login.Unlock()
		b.render(w, "酷狗未能生成二维码，请稍后重试。", nil)
		return
	}
	png := session.Image.PNG
	if len(png) == 0 && session.Image.URL != "" {
		png, _ = qrcode.Encode(session.Image.URL, qrcode.Medium, 256)
	}
	if len(png) == 0 {
		b.login.Unlock()
		b.render(w, "酷狗没有返回可用二维码。", nil)
		return
	}
	go func() {
		defer b.login.Unlock()
		ctx, cancel := context.WithTimeout(context.Background(), session.Timeout)
		defer cancel()
		session.Poll(ctx, func(_ platform.QRLoginUpdate, _ error) {})
	}()
	b.render(w, "二维码两分钟内有效。", png)
}

func (b *bridge) script(w http.ResponseWriter, _ *http.Request) {
	origin, _ := json.Marshal(b.origin)
	key, _ := json.Marshal(b.key)
	content := strings.NewReplacer("__CODA_ORIGIN__", string(origin), "__CODA_SOURCE_KEY__", string(key)).Replace(sourceScript)
	w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
	w.Header().Set("Content-Disposition", `attachment; filename="Coda-MusicBot-Source.js"`)
	io.WriteString(w, content)
}

func (b *bridge) resolve(w http.ResponseWriter, r *http.Request) {
	private(w)
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	respond := func(status int, key, value string) {
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(map[string]string{key: value})
	}
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+b.key)) != 1 {
		respond(http.StatusUnauthorized, "error", "音源密钥无效，请重新导入脚本")
		return
	}
	var query struct {
		Hash     string `json:"hash"`
		Duration int    `json:"duration"`
		Quality  string `json:"quality"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&query); err != nil || !hashPattern.MatchString(query.Hash) ||
		query.Duration < 1 || query.Duration > 14400 || decoder.Decode(new(any)) != io.EOF {
		respond(http.StatusBadRequest, "error", "酷狗歌曲标识或时长无效")
		return
	}
	qualities := map[string]platform.Quality{
		"128k": platform.QualityStandard, "320k": platform.QualityHigh,
		"flac": platform.QualityLossless, "flac24bit": platform.QualityHiRes,
	}
	quality, ok := qualities[query.Quality]
	if !ok {
		respond(http.StatusBadRequest, "error", "不支持的音质")
		return
	}
	select {
	case b.slots <- struct{}{}:
		defer func() { <-b.slots }()
	default:
		respond(http.StatusTooManyRequests, "error", "音源正在处理其他请求")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 17*time.Second)
	defer cancel()
	address, err := b.kugou.CodaAudioURL(ctx, query.Hash, query.Duration, quality, probe)
	if err != nil {
		message := err.Error()
		if errors.Is(err, platform.ErrAuthRequired) {
			message = "酷狗还未登录，请在管理页重新扫码"
		}
		respond(http.StatusUnprocessableEntity, "error", message)
		return
	}
	respond(http.StatusOK, "url", address)
}
