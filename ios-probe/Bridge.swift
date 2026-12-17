// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import MusicCore
import AVFoundation

let sourceOrder = ["netease", "qqmusic", "kugou", "kuwo", "soda", "bilibili"]
let sourceNames = ["netease":"网易云音乐", "qqmusic":"QQ 音乐", "kugou":"酷狗音乐",
                   "kuwo":"酷我音乐", "soda":"汽水音乐", "bilibili":"哔哩哔哩"]
let qualityNames = ["hires":"Hi-Res", "lossless":"无损", "high":"高品质", "standard":"标准"]
func bytesText(_ n: Int64) -> String {
    n > 0 ? ByteCountFormatter.string(fromByteCount:n,countStyle:.file) : "大小未知"
}
func explain(_ code:String) -> String {
    switch code {
    case "ok": return "成功"
    case "network": return "未能连接或平台未返回有效结果"
    case "timeout": return "响应超时，请稍后重试"
    case "input": return "输入无效"
    case "auth": return "此资源需要平台账号"
    case "verify": return "平台要求设备验证"
    case "preview": return "只有试听片段或音频不完整"
    case "protected": return "需要平台专用下载流程"
    case "duration": return "缺少可核实的曲目时长"
    case "limit","http429": return "平台请求过于频繁，请稍后再试"
    case "unavailable","unsupported","missing": return "当前平台或音质不可用"
    case "format": return "音频格式不受支持或无法识别"
    case "link": return "没有可用的安全音频地址"
    case "size","checksum","changed": return "文件长度或内容校验失败"
    case "range": return "服务器分段响应异常"
    case "large": return "文件超过 600 MiB"
    case "decode": return "iOS 无法读取此音频"
    case "storage": return "无法保存，请检查设备空间"
    case "busy": return "已有下载正在进行"
    case "expired","http403","http410": return "链接失效或无权限，请重新检测"
    case "adapter": return "平台接口运行异常"
    case "canceled": return "已取消"
    case "bridge": return "没有收到有效的内核响应"
    default: return code.hasPrefix("http") ? "服务器返回 HTTP " + String(code.dropFirst(4)) : "处理失败"
    }
}
struct CheckRow: Decodable, Identifiable {
    let Name, ID: String
    let Passed: Bool
    var id: String { Name }
    var label: String { sourceNames[Name] ?? Name }
}
struct Report: Decodable {
    let Echo, System, CPU, Compiler: String
    let Checks: [CheckRow]
    var count: Int { Checks.filter { $0.Passed }.count }
}
struct Track: Decodable, Identifiable {
    let ID, Title, Artist, Album: String
    let Seconds: Int64
    var id: String { ID }
    var time: String { Seconds>0 ? String(format:"%d:%02d",Int(Seconds/60), Int(Seconds%60)) : "—" }
}
struct Selection: Identifiable {
    let source: String
    let track: Track
    var id: String { source + "|" + track.ID }
    var sourceName: String { sourceNames[source] ?? source }
}
struct Results: Decodable { let Status: String; let Songs: [Track]? }
struct Offer: Decodable, Identifiable {
    let Status, Ticket, Prefix, Format, Quality: String
    let Size, Seconds: Int64
    let Rate, Bits, Kbps: Int
    var id:String { Ticket }
    var signature:String { "\(Prefix)-\(Size)" }
    var grade:String { qualityNames[Quality] ?? Quality }
    var title:String { grade + " · " + Format.uppercased() }
    var summary:String {
        var fields = [bytesText(Size)]
        if Bits > 0 && Rate > 0 {
            fields.append("\(Bits) bit / " + String(format:"%g kHz",Double(Rate)/1000))
        } else if Kbps > 0 { fields.append("约 \(Kbps) kbps") }
        return fields.joined(separator:" · ")
    }
    var rank:Int { (["standard","high","lossless","hires"].firstIndex(of:Quality) ?? 0)*1000000+Kbps }
}
struct TransferInfo: Decodable { let Status:String; let Bytes, Total:Int64 }
func inWorker<T>(_ work:@escaping ()->T) async -> T {
    await withCheckedContinuation { c in
        DispatchQueue.global(qos:.userInitiated).async { c.resume(returning:work()) }
    }
}

enum Bridge {
    static func parse<T:Decodable>(_ value:String?) -> T? {
        guard let data = value?.data(using:.utf8) else {return nil}
        return try? JSONDecoder().decode(T.self,from:data)
    }
    static func check() -> Report? {
        let key="音乐测试 🎧 "+UUID().uuidString
        guard let r:Report=parse(ProbeCheck(key)), r.Echo==key, r.Checks.count==6,
              Set(r.Checks.map{$0.Name})==Set(sourceOrder) else {return nil}
        return r
    }
    static func search(_ source:String, _ word:String) -> Results {
        parse(ProbeSearch(source,word)) ?? Results(Status:"bridge",Songs:nil)
    }
    static func inspect(_ item:Selection, _ level:String) -> Offer? {
        parse(ProbeInspect(item.source,item.track.ID,level,item.track.Seconds))
    }
    static func start(_ key:String, _ dir:String) -> String {
        let s:String? = ProbeBegin(key,dir)
        return s ?? "bridge"
    }
    static func poll(_ key:String) -> TransferInfo {
        parse(ProbeProgress(key)) ?? TransferInfo(Status:"bridge",Bytes:0,Total:0)
    }
    static func cancel(_ key:String) { ProbeCancel(key) }
    static func release(_ key:String) { ProbeForget(key) }
}

enum Storage {
    static let fm=FileManager.default
    static var inbox:URL { fm.temporaryDirectory.appendingPathComponent("AudioProbe",isDirectory:true) }
    static var library:URL { fm.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("下载",isDirectory:true) }
    static func safeName(_ s:String) -> String {
        let chars = CharacterSet(charactersIn:"/:\\?%*|\"<>").union(.controlCharacters).union(.newlines)
        var name=s.components(separatedBy:chars).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
        while name.utf8.count>156 {name.removeLast()}
        if name.isEmpty || name.hasPrefix(".") {return "MusicCore"}
        return name
    }
    static func destination(_ name:String, _ ext:String, _ folder:URL) -> URL {
        var i=1
        var target=folder.appendingPathComponent(name).appendingPathExtension(ext)
        while fm.fileExists(atPath:target.path) {
            i+=1
            target=folder.appendingPathComponent("\(name) (\(i))").appendingPathExtension(ext)
        }
        return target
    }
    static func verify(_ file:URL,seconds:Int64) async -> String {
        let asset=AVURLAsset(url:file, options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        do {
            let tracks=try await asset.loadTracks(withMediaType:.audio)
            let time=try await asset.load(.duration)
            let actual=CMTimeGetSeconds(time)
            let playable=try await asset.load(.isPlayable)
            guard playable && !tracks.isEmpty && actual.isFinite && actual>0 else {return "decode"}
            let expected=Double(seconds)
            guard seconds>0 && abs(actual-expected)<=min(12,max(2.5,expected*0.025)) else {return "preview"}
            return "ok"
        } catch {return "decode"}
    }
}
