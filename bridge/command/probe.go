// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"strings"
	"time"
)

var errAudio = errors.New("not a complete ordinary audio file")

var mediaClient = &http.Client{
	Timeout: 5 * time.Second,
	CheckRedirect: func(req *http.Request, previous []*http.Request) error {
		if len(previous) >= 3 || !officialMedia(req.URL) {
			return errAudio
		}
		return nil
	},
}

func officialMedia(address *url.URL) bool {
	if address == nil || address.Scheme != "https" || address.User != nil || address.Fragment != "" ||
		(address.Port() != "" && address.Port() != "443") {
		return false
	}
	host := strings.ToLower(address.Hostname())
	for _, domain := range []string{"kugou.com", "kgimg.com", "kugou.net"} {
		if host == domain || strings.HasSuffix(host, "."+domain) {
			return true
		}
	}
	return false
}

func readAudio(ctx context.Context, rawURL string, offset int64) ([]byte, int64, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil || !officialMedia(req.URL) {
		return nil, 0, errAudio
	}
	req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", offset, offset+4095))
	resp, err := mediaClient.Do(req)
	if err != nil {
		return nil, 0, errAudio
	}
	defer resp.Body.Close()
	var size int64
	switch {
	case resp.StatusCode == http.StatusPartialContent:
		var start, end int64
		_, err := fmt.Sscanf(resp.Header.Get("Content-Range"), "bytes %d-%d/%d", &start, &end, &size)
		if err != nil || start != offset || end < start || end > offset+4095 || size <= end {
			return nil, 0, errAudio
		}
	case resp.StatusCode == http.StatusOK && offset == 0:
		size = resp.ContentLength
	default:
		return nil, 0, errAudio
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if err != nil || len(raw) < 4 || size <= offset {
		return nil, 0, errAudio
	}
	return raw, size, nil
}

func probe(ctx context.Context, rawURL string, duration int) (string, error) {
	data, size, err := readAudio(ctx, rawURL, 0)
	if err != nil {
		return "", err
	}
	var tagSize int64
	if len(data) >= 10 && bytes.Equal(data[:3], []byte("ID3")) {
		for _, b := range data[6:10] {
			if b >= 128 {
				return "", errAudio
			}
		}
		tagSize = 10 + int64(data[6])<<21 + int64(data[7])<<14 + int64(data[8])<<7 + int64(data[9])
		if data[3] == 4 && data[5]&16 != 0 {
			tagSize += 10
		}
		if tagSize > 16<<20 || tagSize+4 >= size {
			return "", errAudio
		}
		if tagSize+42 > int64(len(data)) {
			next, nextSize, err := readAudio(ctx, rawURL, tagSize)
			if err != nil || nextSize != size {
				return "", errAudio
			}
			data = next
		} else {
			data = data[tagSize:]
		}
	}
	return classify(data, size-tagSize, duration)
}

func classify(data []byte, size int64, duration int) (string, error) {
	if len(data) < 4 || size <= 0 || duration <= 0 {
		return "", errAudio
	}
	if len(data) >= 42 && bytes.Equal(data[:4], []byte("fLaC")) &&
		data[4]&127 == 0 && data[5] == 0 && data[6] == 0 && data[7] == 34 {
		info := binary.BigEndian.Uint64(data[18:26])
		sampleRate := info >> 44
		samples := info & ((1 << 36) - 1)
		if sampleRate == 0 || samples == 0 ||
			math.Abs(float64(samples)/float64(sampleRate)-float64(duration)) > math.Max(2, float64(duration)*0.02) {
			return "", errAudio
		}
		return "flac", nil
	}
	frame := binary.BigEndian.Uint32(data[:4])
	version, layer, index, rate := (frame>>19)&3, (frame>>17)&3, (frame>>12)&15, (frame>>10)&3
	if frame>>21 != 0x7ff || version == 1 || layer != 1 || index == 0 || index == 15 || rate == 3 {
		return "", errAudio
	}
	average := float64(size) * 8 / (float64(duration) * 1000)
	if average < 56 || average > 330 {
		return "", errAudio
	}
	return "mp3", nil
}
