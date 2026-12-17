// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

struct SourceResult {
    let songs:[Track]
    let status:String
    let elapsed:Double
    var note:String {
        status=="ok" ? "\(songs.count) 首 · "+String(format:"%.2f s",elapsed) : explain(status)
    }
}
struct DownloadState {
    let name, ticket:String
    var current:Int64=0
    var total:Int64
    var state="running"
    var detail:String {
        if state=="checking" {return "正在校验音频时长和格式"}
        if state=="canceling" {return "正在取消"}
        if state=="ok" {return "已保存到「文件」› 我的 iPhone › MusicCore"}
        if state != "running" {return explain(state)}
        let received=current==0 ? "0 KB" : bytesText(current)
        return total>0 ? received + " / " + bytesText(total) : received
    }
}
@MainActor final class Lab: ObservableObject {
    @Published var report:Report?
    @Published var probing=false
    @Published var answers=[String:SourceResult]()
    @Published var requests=[String]()
    @Published var pending=Set<String>()
    @Published var lastWord=""
    @Published var history=UserDefaults.standard.stringArray(forKey:"diagnostics020") ?? []
    @Published var transfer:DownloadState?
    @Published var active=false
    @Published var files=[URL]()
    @Published var tab=0
    @Published var storageError:String?
    private var cancelRequested=false

    init(){
        try? Storage.fm.removeItem(at:Storage.inbox)
        reload()
        check()
    }
    func note(_ text:String) {
        let clock=DateFormatter()
        clock.dateFormat="HH:mm:ss"
        history.append("\(clock.string(from:Date()))  \(text)")
        if history.count>90 {history.removeFirst(history.count-90)}
        UserDefaults.standard.set(history,forKey:"diagnostics020")
    }
    func clear() {
        history.removeAll()
        UserDefaults.standard.removeObject(forKey:"diagnostics020")
    }
    var summary:String {
        var lines=["MusicCore 0.2.0 / 05df3b4","iOS "+UIDevice.current.systemVersion]
        if let r=report {
            lines += ["\(r.Compiler) · \(r.System)/\(r.CPU)","离线 \(r.count)/6"]
            for row in r.Checks {
                let detail=answers[row.Name]?.note ?? "未测"
                let flag=row.Passed ? "通过" : "未通过"
                lines.append("\(row.label)  离线\(flag)  搜索\(detail)")
            }
        }
        lines.append("最近记录")
        return (lines+history).joined(separator:"\n")
    }
    func check(){
        guard !probing else{return}
        probing=true
        Task {
            report=await inWorker {Bridge.check()}
            probing=false
            note("离线自检 \(report?.count ?? 0)/6")
        }
    }
    func search(_ query:String,source:String) {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty, pending.isEmpty else{return}
        lastWord=term
        requests=source=="all" ? sourceOrder : [source]
        answers=[:]
        pending=Set(requests)
        note("开始搜索 · \(requests.count) 个平台")
        for id in requests {
            Task {
                let begin=Date()
                let v=await inWorker {Bridge.search(id,term)}
                let summary=SourceResult(songs:v.Songs ?? [],status:v.Status,elapsed:Date().timeIntervalSince(begin))
                answers[id]=summary
                pending.remove(id)
                note("\(sourceNames[id] ?? id) · 搜索 · \(summary.note) [\(v.Status)]")
            }
        }
    }
    func reload(){
        let fm=Storage.fm
        do {
            try fm.createDirectory(at:Storage.library,withIntermediateDirectories:true)
            let filesOnDisk=try fm.contentsOfDirectory(at:Storage.library,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey],options:.skipsHiddenFiles)
            files=filesOnDisk.filter { file in
                ["mp3","flac","wav","m4a","aac"].contains(file.pathExtension.lowercased()) &&
                (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true
            }.sorted { left,right in
                let a=try? left.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                let b=try? right.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                return (a ?? .distantPast) > (b ?? .distantPast)
            }
            storageError=nil
        } catch {storageError=explain("storage")}
    }
    func remove(_ url:URL) {
        guard files.contains(url) else{return}
        do {try Storage.fm.removeItem(at:url);reload()} catch {storageError="删除失败"}
    }
    func cancel(){
        guard active,let job=transfer else{return}
        cancelRequested=true
        transfer?.state="canceling"
        Bridge.cancel(job.ticket)
    }
    func download(_ item:Selection,_ opt:Offer){
        guard !active else{return}
        active=true; cancelRequested=false
        let song=item.track
        let prefix=item.sourceName+" · "+opt.title
        transfer=DownloadState(name:song.Title,ticket:opt.Ticket,total:opt.Size)
        note(prefix+" · 开始下载")
        Task {
            let tmp=Storage.inbox.appendingPathComponent(opt.Ticket).appendingPathExtension(opt.Format)
            defer {
                Bridge.release(opt.Ticket)
                try? Storage.fm.removeItem(at:tmp)
                active=false
            }
            @MainActor func finish(_ state:String){
                transfer?.state=state
                let size=(transfer?.current ?? 0)>0 ? bytesText(transfer?.current ?? 0) : ""
                let text=state=="ok" ? "已保存 \(size)" : explain(state)
                note(prefix+" · "+text+" [\(state)]")
            }
            do {
                try Storage.fm.createDirectory(at:Storage.inbox,withIntermediateDirectories:true)
                guard !cancelRequested else {finish("canceled");return}
                let start=Bridge.start(opt.Ticket,Storage.inbox.path)
                guard start=="running" else {finish(start);return}
                while true {
                    let info=Bridge.poll(opt.Ticket)
                    transfer?.current=info.Bytes
                    transfer?.total=info.Total
                    if info.Status != "running" {
                        if cancelRequested {finish("canceled");return}
                        guard info.Status=="ok" else {finish(info.Status);return}
                        break
                    }
                    try? await Task.sleep(nanoseconds:180_000_000)
                }
                transfer?.state="checking"
                let outcome=await Storage.verify(tmp,seconds:opt.Seconds)
                guard !cancelRequested else {finish("canceled");return}
                guard outcome=="ok" else {finish(outcome);return}
                let base=Storage.safeName([song.Artist,song.Title].filter{!$0.isEmpty}.joined(separator:" - "))
                try Storage.fm.createDirectory(at:Storage.library,withIntermediateDirectories:true)
                let dest=Storage.destination(base,opt.Format,Storage.library)
                try Storage.fm.moveItem(at:tmp,to:dest)
                finish("ok")
                reload()
            } catch {finish("storage")}
        }
    }
}

@MainActor final class Offers: ObservableObject {
    @Published var choices=[Offer]()
    @Published var checked=[String:String]()
    @Published var checking=false
    @Published var failed=false
    let order=["hires","lossless","high","standard"]

    func inspect(_ item:Selection,lab:Lab) async {
        guard !checking else{return}
        checking=true; choices=[]; checked=[:]; failed=false
        defer {checking=false}
        // Without a login the KuGou adapter follows one path regardless of requested tier.
        let tiers = item.source=="kugou" ? ["hires"] : (item.source=="bilibili" ? ["lossless","high","standard"] : order)
        for grade in tiers {
            if Task.isCancelled {return}
            let o=await inWorker {Bridge.inspect(item,grade)}
            if Task.isCancelled {return}
            let label=item.source=="kugou" ? "可用音质" : qualityNames[grade] ?? grade
            let status=o?.Status ?? "bridge"
            var description=explain(status)
            if let o=o,status=="ok" {
                let duplicate=choices.contains(where:{$0.signature==o.signature})
                if !duplicate {
                    choices.append(o)
                    choices.sort{$0.rank>$1.rank}
                }
                description=(duplicate ? "与已有文件相同 · " : "")+o.title
            }
            checked[grade]=description
            lab.note(item.sourceName+" · "+label+" · "+description+" [\(status)]")
            if ["limit","http429","protected","verify","duration"].contains(status) {break}
        }
        failed=choices.isEmpty
    }
}
