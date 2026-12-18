// SPDX-License-Identifier: GPL-3.0-only
package probe

import (
    "testing"
    "encoding/json"
    "fmt"
    "sync"
)

func TestRoundTrip(t *testing.T) {
    var g sync.WaitGroup
    for i:=0;i<12;i++ {
        i:=i
        g.Add(1)
        go func(){
            defer g.Done()
            key:=fmt.Sprintf("录音 🎧 / %d",i)
            var r report
            if err:=json.Unmarshal([]byte(Check(key)), &r); err!=nil || len(r.Checks)!=6 || r.Echo!=key {
                t.Error("bad round-trip",r,err)
                return
            }
            for _, row:=range r.Checks {
                if !row.Passed { t.Error(row.Name,row.ID) }
            }
            if i==0 { t.Logf("adapters: %+v",r.Checks) }
        }()
    }
    g.Wait()
}
func TestRejectEmpty(t *testing.T) {
    for _, name:=range []string{"qqmusic", "unknown"} {
        var v results
        if json.Unmarshal([]byte(Search(name,"  ")), &v)!=nil || v.Status!="input" { t.Error(name) }
    }
}
