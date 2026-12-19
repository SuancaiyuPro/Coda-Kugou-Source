// SPDX-License-Identifier: GPL-3.0-only
package probe
import (
    "bytes"
    "compress/gzip"
    "encoding/base64"
    "image"
    "image/jpeg"
    "io"
    "os"
    "path/filepath"
    "testing"
    "go.senan.xyz/taglib"
)

// 0.4 seconds of synthesized silence, 44.1 kHz stereo.
func TestMusicCoreTags(t *testing.T){
    for format,encoded:=range map[string]string{
        "mp3":"H4sIAAAAAAACA/N0MWZhAAGlkOBgVyDNx8DA7JNYlmZmqGeuZ2hgzIAA/38HMBACnnlp+UCKH4gFGRhkJjKIgoAKGBiDgSMYBIBBPBjkgkENGHSBwEwwWAEG28DgKBhcAYNHYPARDP6DAMheoJOTgU42tER2jAprBIQhMzE4POs1ulv//56QwsD/gYEhE8jhYGDgVWBgYASiJUAukGnSwMDA4uPo62oMDAeD0JEHBtzv/39PSnHoxx9BoSMZjMbQaAyNxtBoDI3G0GgMjcbQaAyNxtBoDI3G0GgMjcbQaAyNxtBoDI3G0GgMjcbQaAyNxtBoDI3G0GgMDTMAANaNTT29HAAA",
        "flac":"H4sIAAAAAAACA+3KoQrCUBSA4TM1iYwxDAuGYZaLQ3DJshkXLcahW1EUDILBYFJ8AK0+hkkYWK2+gkbj2txY8RWE/4PDPT/nxkHoi0jbFDN/dBGjfvc+IsP31j0fHlfPVol/GiWtS02k08j/BOE67jvKVU63p+XdzCdaTJbTaDX4ve3EFgAAAAAAAAAAAAAA8P+ydGzJrNyNY1HavKx9VlQlKusWZenGquqvZ9lKvo1hYmCYIAAA",
        "m4a":"H4sIAAAAAAACA70Ty0oDMXB2+0DBQ/GBIj20UG9arJaqtyoiPehJFBUPTZvdtjbprpu0oKfe9eDBnxD6E4Lf4U2od+86Sbc0tSAI4pDJPDKTeSUAkHTljX+U300B2KBoQ3gccQMAptzAcZDecUrkqw2HpFMt5LK5nWxuPQd7qannpe10Ilq+T/7PDhA54J7XwZQY79QpjEGkD2A9gAVqjcAat/ouF+FHsHFdy4A0kb+UTR0zMnkbxjV01u/jZhwqBdKkw4Qceah7o6Gv9c5pgyCT4vR77b19gFL/5EULa3XKguGJ8Not0/IYZVoiLcocZWM98kbLRSYh+NilGTrQJ2nguEYJM+2ApcLkzoSsMOSvhBTUsLngfp5MlG1DYpgqQsERVOixdbvdFTSLIl0sLmifD9ymezHUxGYTp28QR86yVelC6jaFo4FZ3Z5BlL7KFjOpGpEVzoW0jGe3RoVKv4gY/yOcF7LqGbFXEZdFzadKCDzGwpytz0+daaXmw+jEzJS0qVT9O+eOHPYxbQ4VH0JAfJ+Zg11tDF5O5kl6nh4c0c56APhzXfy5W/hxN78ATXp/JPUDAAA=",
    } {
        t.Run(format,func(t *testing.T){
            dir:=t.TempDir()
            compressed,e:=base64.StdEncoding.DecodeString(encoded)
            if e!=nil {t.Fatal(e)}
            z,e:=gzip.NewReader(bytes.NewReader(compressed))
            if e!=nil {t.Fatal(e)}
            b,e:=io.ReadAll(z);z.Close()
            if e!=nil {t.Fatal(e)}
            path:=filepath.Join(dir,"track."+format)
            if e=os.WriteFile(path,b,0600);e!=nil {t.Fatal(e)}
            var pic bytes.Buffer
            if e=jpeg.Encode(&pic,image.NewRGBA(image.Rect(0,0,16,16)),nil);e!=nil {t.Fatal(e)}
            if e=os.WriteFile(filepath.Join(dir,"cover.jpg"),pic.Bytes(),0600);e!=nil {t.Fatal(e)}
            if !WriteMetadata(dir,format,`{"title":"测试","artist":"A & B","album":"Album","lyrics":"[00:01]第一行\n[00:02]第二行"}`) {t.Fatal("cannot write or verify tags")}
            if !bytes.Contains([]byte(FileSpecs(path)),[]byte(`"Rate":44100`)) {t.Fatal("sample rate",FileSpecs(path))}
            art,e:=taglib.ReadImage(path)
            if e!=nil || !bytes.Equal(art,pic.Bytes()){t.Fatal("cover mismatch",e)}
        })
    }
    if WriteMetadata(t.TempDir(),"../bad","{}"){t.Fatal("invalid format")}
}
