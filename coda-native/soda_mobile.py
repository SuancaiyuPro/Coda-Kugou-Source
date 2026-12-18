"""Adapt the pinned MusicBot-Go downloader to the app's network and file APIs."""
from pathlib import Path
file = Path("plugins/soda/client.go")
src = file.read_text()
a = src.index("func (c *Client) downloadAndDecryptOnce(")
b = src.index("func (c *Client) fetchPlayInfos(", a)
body = src[a:b]
def change(old,new):
    global body
    assert body.count(old)==1,old
    body=body.replace(old,new)
change("resp, err := c.httpClient.Do(req)", """client := c.httpClient
    if transport, ok := ctx.Value(mobileTransportKey{}).(http.RoundTripper); ok {
        client = &http.Client{Transport: transport}
    }
    resp, err := client.Do(req)""")
change("encryptedData, err := io.ReadAll(resp.Body)", """if info.Size<=0 || info.Size>160<<20 {return 0,errors.New("invalid mobile transfer size")}
    encryptedData := make([]byte,info.Size)
    _, err = io.ReadFull(resp.Body,encryptedData)
    if err==nil {
        var extra [1]byte
        if n,e:=resp.Body.Read(extra[:]);n!=0 || e!=io.EOF {return 0,errors.New("unexpected media length")}
    }""")
# Do not publish encrypted bytes on a decoder failure.
change("outputPath := destPath", """if playAuth!="" && !decryptSucceeded {return 0,ErrMobileDecode}
    if err:=ctx.Err();err!=nil{return 0,err}
    outputPath := destPath""")
change("outputPath, decrypted, 0o644","outputPath, decrypted, 0o600")
# The iOS app validates the original container with AVAudioFile. There are
# no external command-line programs on the device.
body=body[:body.index("codecName, codecErr := sodaProbeAudioCodec")] + body[body.index("finalInfo, err := os.Stat(outputPath)"):]
src=src[:a]+body+src[b:]
src+="""
type mobileTransportKey struct{}
var ErrMobileDecode = errors.New("soda mobile decode failed")
func WithMobileTransport(ctx context.Context, transport http.RoundTripper) context.Context {
    return context.WithValue(ctx,mobileTransportKey{},transport)
}
"""
file.write_text(src)
