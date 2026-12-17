// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

@main struct MusicCoreProbe: App {
    var body: some Scene { WindowGroup { ProbeView() } }
}

struct ProbeView: View {
    @State private var report: Report?
    @State private var checked = false
    @State private var busy = false
    @State private var selected = "netease"
    @State private var word = ""
    @State private var result: Results?
    @State private var timings = ""
    @State private var history = [String:String]()
    @FocusState private var typing: Bool
    private var accent: Color { Color(red:0.02,green:0.57,blue:0.53) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    header
                        .listRowBackground(Color(red:0.04,green:0.11,blue:0.17))
                }
                Section {
                    if let r = report {
                        ForEach(r.Checks) { row in
                            HStack(spacing:12) {
                                Image(systemName:row.Passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundColor(row.Passed ? accent : .red)
                                Text(row.label)
                                Spacer()
                                Text(row.Passed ? "通过" : "未通过")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }.accessibilityElement(children:.combine)
                        }
                    } else {
                        Text(checked ? "没有收到有效的 Go 返回值" : "正在初始化六个平台…")
                    }
                    Button { start() } label: {
                        Label("重新自检",systemImage:"arrow.clockwise")
                    }.disabled(busy)
                } header: { Text("离线自检") } footer: {
                    Text("检查 Swift 与 Go 双向传值、歌曲链接识别和无效链接拒绝。通过后可单独测试联网搜索。")
                }
                Section {
                    Picker("平台",selection:$selected) {
                        ForEach(sourceNames.keys.sorted(),id:\.self) { key in
                            Text(sourceNames[key] ?? key).tag(key)
                        }
                    }.disabled(busy).onChange(of:selected) { _ in result = nil; timings = "" }
                    TextField("输入歌名或歌手",text:$word)
                        .focused($typing).submitLabel(.search).disabled(busy)
                        .onChange(of:word) { _ in result = nil; timings = "" }
                        .onSubmit { if ready { search() } }
                    Button { search() } label: {
                        HStack {
                            Label("搜索前 5 条", systemImage:"magnifyingglass")
                            Spacer()
                            if busy && checked { ProgressView() }
                        }
                    }.disabled(!ready)
                    if let r = result {
                        HStack {
                            Text(describe(r)).font(.subheadline)
                            Spacer()
                            Text(timings).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ForEach(Array((r.Songs ?? []).enumerated()),id:\.offset) { _, song in
                            VStack(alignment:.leading,spacing:4) {
                                Text(song.Title).lineLimit(2)
                                if !song.Artist.isEmpty { Text(song.Artist).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                } header: { Text("可选 · 联网搜索") } footer: {
                    Text("点搜索后才会将关键词发给所选平台。仅查询歌名和歌手，不登录、不下载。网络、地区或平台限制都可能影响结果。")
                }
                Section {
                    ShareLink(item:summary) { Label("分享测试报告",systemImage:"square.and.arrow.up") }
                } footer: {
                    Text("报告不含搜索词和歌名。内核使用 MusicBot-Go 05df3b4。")
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("MusicCore")
            .navigationBarTitleDisplayMode(.inline)
            .tint(accent)
        }
        .onAppear { if !checked && !busy { start() } }
    }
    private var header: some View {
        VStack(alignment:.leading,spacing:10) {
            Label("原生内核测试   /   0.1.0", systemImage:"waveform")
                .font(.subheadline.weight(.semibold)).foregroundColor(Color.mint)
            if let r = report {
                Text("\(r.count) / \(r.Checks.count)  通过").font(.largeTitle.bold().monospacedDigit())
                Text("\(r.System) · \(r.CPU) · \(r.Compiler)").font(.footnote.monospaced())
            } else {
                Text(checked ? "自检失败" : "正在检测…").font(.title.bold())
            }
        }.padding(.vertical,9).foregroundColor(.white)
    }
    private var ready: Bool {
        !busy && report != nil && !word.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    private var summary: String {
        var lines = ["MusicCore 0.1.0 / 05df3b4", "iOS " + UIDevice.current.systemVersion]
        if let r = report {
            lines += ["\(r.Compiler) · \(r.System)/\(r.CPU)", "离线 \(r.count)/\(r.Checks.count)"]
            for row in r.Checks {
                let local = row.Passed ? "通过" : "失败"
                let remote = history[row.Name] ?? "未测"
                lines.append("\(row.label)  离线\(local)  搜索\(remote)")
            }
        } else { lines.append(checked ? "桥接失败" : "检测中") }
        return lines.joined(separator:"\n")
    }
    private func describe(_ r:Results) -> String {
        switch r.Status {
        case "ok": return "返回 \(r.Songs?.count ?? 0) 条结果"
        case "timeout": return "搜索超时"
        case "network": return "未能获取平台结果"
        case "input": return "请输入 1 到 80 个字符"
        case "adapter": return "平台代码执行异常"
        default: return "无法读取内核返回值"
        }
    }
    private func start() {
        guard !busy else { return }
        busy = true; checked = false; report = nil
        Task { @MainActor in
            report = await Task.detached(priority:.userInitiated) { Bridge.check() }.value
            checked = true; busy = false
        }
    }
    private func search() {
        guard ready else { return }
        typing = false; busy = true; result = nil
        let key = selected, query = word, start = Date()
        Task { @MainActor in
            let r = await Task.detached(priority:.userInitiated) { Bridge.search(key,query) }.value
            timings = String(format:"%.2f s",Date().timeIntervalSince(start))
            result = r; history[key] = describe(r) + " " + timings
            busy = false
        }
    }
}
