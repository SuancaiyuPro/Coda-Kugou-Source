// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "bytes"
    "encoding/binary"
    "strings"
    "time"

    "github.com/liuran001/MusicBot-Go/bot/platform"
)

func validSodaSession(s string) bool {
    if len(s)<8 || len(s)>512 {return false}
    for _,v:=range s {
        if !(v>='0' && v<='9' || v>='A' && v<='Z' || v>='a' && v<='z' || strings.ContainsRune("-_.=",v)){return false}
    }
    return true
}

// Read the codec configuration, never trust the requested quality label.
// Config offsets include the MP4 box type, version and metadata header.
func sodaTier(b []byte,o *offer) {
    for _,kind:=range []string{"dfLa","alac"} {
        i:=bytes.Index(b,[]byte(kind))
        if i<4 {continue}
        size:=int(binary.BigEndian.Uint32(b[i-4:i]))
        if size>len(b)-i+4 || size<36 {continue}
        var rate,bits int
        if kind=="dfLa" {
            if size<50 || b[i+8]&127!=0 || !bytes.Equal(b[i+9:i+12],[]byte{0,0,34}) {continue}
            packed:=binary.BigEndian.Uint64(b[i+22:i+30])
            rate=int(packed>>44)
            bits=int((packed>>36)&31)+1
        } else {
            if size!=36 {continue}
            rate=int(binary.BigEndian.Uint32(b[i+28:i+32]))
            bits=int(b[i+13])
        }
        if rate<8000 || rate>768000 || bits<8 || bits>32 {continue}
        o.Rate,o.Bits,o.Quality=rate,bits,"lossless"
        if bits>=24 && rate>=44100 {o.Quality="hires"}
        return
    }
}

func sodaOffer(b []byte,size,seconds int64,info platform.DownloadInfo,raw string)(*resolved,error){
    if size<=0 || size>limitSize || len(b)<16 {return nil,issue("size")}
    var auth string
    sample:=b
    mp4:=string(b[4:8])=="ftyp"
    meta:=b
    if mp4 {
        for pos:=0; pos+8<=len(b); {
            n:=int(binary.BigEndian.Uint32(b[pos:]))
            if n<8 {break}
            kind:=string(b[pos+4:pos+8])
            if kind=="mdat" {meta=b[:pos];break}
            if kind=="moov" {meta=b[pos:min(len(b),pos+n)];break}
            pos+=n
        }
        // Only the container prefix is clear. Coda processes protected samples
        // locally after the complete, size-checked transfer.
        sample=b[:16]
        if bytes.Contains(meta,[]byte("enca")) || bytes.Contains(meta,[]byte("senc")) {
            auth=strings.TrimSpace(info.Headers["X-Soda-Play-Auth"])
            if auth=="" || len(auth)>8192 {return nil,issue("auth")}
        }
    }
    o,err:=describe(sample,size,seconds,info)
    if err!=nil{return nil,err}
    if mp4 {sodaTier(meta,&o)}
    o.Prefix=hashHead(b)
    o.DownloadOnly=true
    exp:=time.Now().Add(10*time.Minute)
    if info.ExpiresAt!=nil && info.ExpiresAt.Before(exp) {exp=*info.ExpiresAt}
    if !exp.After(time.Now()){return nil,issue("expired")}
    return &resolved{offer:o,info:info,link:raw,expires:exp,prefixBytes:len(b),sodaMedia:true,sodaAuth:auth},nil
}

// Only the native download receiver consumes this. No session cookies, logs,
// URL fragments, public playback headers or persisted descriptors.
func SodaAuth(ticket string) string {
    cache.Lock()
    defer cache.Unlock()
    r:=cache.items[ticket]
    if r==nil || !r.sodaMedia || !r.expires.After(time.Now()) {return ""}
    return r.sodaAuth
}
