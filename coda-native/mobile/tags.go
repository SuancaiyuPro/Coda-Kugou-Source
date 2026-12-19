// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "bytes"
    "encoding/json"
    "os"
    "path/filepath"
    "strings"
    "go.senan.xyz/taglib"
)

// The host supplies a fresh private working directory, never the library file.
func WriteMetadata(directory, format, raw string) (ok bool) {
    defer func(){ if recover()!=nil {ok=false} }()
    switch format { case "mp3","flac","m4a": default: return false }
    if !filepath.IsAbs(directory) || len(raw)>1024*1024 {return false}
    path:=filepath.Join(directory,"track."+format)
    st,e:=os.Lstat(path)
    if e!=nil || !st.Mode().IsRegular() || st.Size()<=0 || st.Size()>limitSize {return false}
    var meta struct{ Title, Artist, Album, Lyrics string }
    if json.Unmarshal([]byte(raw),&meta)!=nil {return false}
    tags:=map[string][]string{}
    clean:=strings.NewReplacer("\x00","","\v"," ","\t"," ")
    for key,v:=range map[string]string{taglib.Title:meta.Title,taglib.Artist:meta.Artist,taglib.Album:meta.Album,taglib.Lyrics:meta.Lyrics} {
        if s:=strings.TrimSpace(clean.Replace(v));s!="" {tags[key]=[]string{s}}
    }
    if len(tags[taglib.Title])==0 || taglib.WriteTags(path,tags,0)!=nil {return false}
    pic:=filepath.Join(directory,"cover.jpg")
    if st,e:=os.Lstat(pic); e==nil {
        if !st.Mode().IsRegular() || st.Size()>3<<20 {return false}
        b,e:=os.ReadFile(pic)
        if e!=nil || !bytes.HasPrefix(b,[]byte{0xff,0xd8}) || taglib.WriteImage(path,b)!=nil {return false}
    }
    read,e:=taglib.ReadTags(path)
    if e!=nil {return false}
    for key,values:=range tags {
        if len(read[key])==0 || strings.ReplaceAll(read[key][0],"\r\n","\n")!=strings.ReplaceAll(values[0],"\r\n","\n"){return false}
    }
    return true
}

func FileSpecs(path string) (result string) {
    defer func(){if recover()!=nil {result=""}}()
    p,err:=taglib.ReadProperties(path)
    if err!=nil || p.SampleRate==0 || p.Channels==0 {return ""}
    codec:=p.InnerCodec
    if codec=="" {codec=p.Format}
    if codec=="mpeg" && filepath.Ext(path)==".mp3" {codec="mp3"}
    return encode(struct{ Codec string; Rate,Bits,Channels,Kbps uint; Millis int64 }{
        strings.ToUpper(codec),p.SampleRate,p.BitDepth,p.Channels,p.BitRate,p.Length.Milliseconds()})
}
