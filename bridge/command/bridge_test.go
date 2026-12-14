package main

import (
	"bytes"
	"encoding/binary"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestClassify(t *testing.T) {
	const duration = 414
	flac := make([]byte, 42)
	copy(flac, "fLaC")
	flac[7] = 34
	binary.BigEndian.PutUint64(flac[18:26], uint64(44100)<<44|uint64(duration*44100))
	mp3 := []byte{255, 251, 224, 0}
	tests := []struct {
		name string
		data []byte
		size int64
		want string
	}{
		{"complete MP3", mp3, 16_560_000, "mp3"},
		{"preview too small", mp3, 400_000, ""},
		{"complete FLAC", flac, 53_000_000, "flac"},
		{"encrypt or unknown", make([]byte, 42), 53_000_000, ""},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			kind, err := classify(test.data, test.size, duration)
			if kind != test.want || (err != nil) != (test.want == "") {
				t.Fatalf("got %q %v, want %q", kind, err, test.want)
			}
		})
	}
	if _, err := classify(flac, 53_000_000, 354); err == nil {
		t.Fatal("accepted wrong FLAC duration")
	}
}

func TestMediaURL(t *testing.T) {
	for _, item := range []struct {
		raw     string
		allowed bool
	}{
		{"https://webfs.kugou.com/song.mp3?token=temporary", true},
		{"https://kugou.com.attacker.example/song.mp3", false},
		{"https://webfs.kugou.com:1234/song.mp3", false},
		{"http://webfs.kugou.com/song.mp3", false},
		{"https://localhost/song.mp3", false},
	} {
		address, _ := url.Parse(item.raw)
		if officialMedia(address) != item.allowed {
			t.Errorf("unexpected decision for %s", item.raw)
		}
	}
}

func TestScriptAndResolveAuthentication(t *testing.T) {
	b := &bridge{origin: "https://audio.example.com", admin: strings.Repeat("a", 24), key: strings.Repeat("b", 24)}
	req := httptest.NewRequest(http.MethodGet, "/source.js", nil)
	w := httptest.NewRecorder()
	b.adminOnly(b.script)(w, req)
	if w.Code != http.StatusUnauthorized || strings.Contains(w.Body.String(), b.key) {
		t.Fatal("unauthenticated source download")
	}
	req.SetBasicAuth("admin", b.admin)
	w = httptest.NewRecorder()
	b.adminOnly(b.script)(w, req)
	body := w.Body.String()
	if w.Code != http.StatusOK || !strings.Contains(body, b.origin) || !strings.Contains(body, b.key) ||
		strings.Contains(body, b.admin) || strings.Contains(body, "__CODA_ORIGIN__") {
		t.Fatal("unexpected script payload")
	}

	post := func(body string, auth bool) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/resolve", bytes.NewBufferString(body))
		if auth {
			req.Header.Set("Authorization", "Bearer "+b.key)
		}
		w := httptest.NewRecorder()
		b.resolve(w, req)
		return w
	}
	if result := post("{}", false); result.Code != 401 {
		t.Fatal(result.Body.String())
	}
	if result := post(`{"hash":"https://example.net","duration":414,"quality":"320k"}`, true); result.Code != 400 {
		t.Fatal(result.Body.String())
	}
	if result := post(`{"hash":"12345678901234567890123456789012","duration":414,"quality":"320k"} {}`, true); result.Code != 400 {
		t.Fatal(result.Body.String())
	}
}
