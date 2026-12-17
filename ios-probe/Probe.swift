// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import AVFoundation

private let ink=Color(red:0.035,green:0.102,blue:0.16)
private let accent=Color(red:0.02,green:0.56,blue:0.52)
private let glow=Color(red:0.35,green:0.95,blue:0.82)
private let tones:[String:Color]=["netease":.red,"qqmusic":.green,"kuwo":.orange,"kugou":.blue,"soda":.teal,"bilibili":.pink]

@main struct MusicCoreProbe: App {
    @StateObject private var lab=Lab()
    var body:some Scene {
        WindowGroup {
            TabView(selection:$lab.tab) {
                Finder().tabItem { Label("搜索",systemImage:"magnifyingglass") }.tag(0)
                FilesView().tabItem { Label("下载",systemImage:"arrow.down.circle") }.tag(1).badge(lab.active ? 1 : 0)
                Diagnostics().tabItem { Label("诊断",systemImage:"waveform.path.ecg") }.tag(2)
            }.environmentObject(lab).tint(accent)
        }
    }
}
private struct Finder:View {
    @EnvironmentObject private var lab:Lab
    @State private var word=""
    @State private var scope="all"
    @State private var selection:Selection?
    @FocusState private var typing:Bool
    private var canSearch:Bool {
        !word.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && word.unicodeScalars.count<=80 && lab.pending.isEmpty
    }
    private var total:Int { lab.answers.values.reduce(0){$0+$1.songs.count} }
    private func submit(){
        guard canSearch else{return}
        typing=false
        lab.search(word,source:scope)
    }
    var body:some View {
        NavigationStack {
            List {
                Section {
                    searchBox.listRowInsets(EdgeInsets()).listRowBackground(ink)
                } footer:{
                    if word.unicodeScalars.count>80 {
                        Text("请将搜索词缩短至 80 个字符以内。").foregroundColor(.red)
                    } else if lab.requests.isEmpty {
                        Text("搜索词仅发给所选平台。点选歌曲后再检测音质。")
                    } else {
                        HStack {
                            Text("“\(lab.lastWord)”").lineLimit(1)
                            Spacer()
                            if !lab.pending.isEmpty {ProgressView().controlSize(.small)}
                            Text("\(lab.answers.count)/\(lab.requests.count) 平台 · \(total) 条").monospacedDigit()
                        }
                    }
                }
                if lab.requests.isEmpty {
                    Section {
                        ForEach(sourceOrder,id:\.self){ id in
                            Button {scope=id; typing=true} label:{
                                HStack {
                                    SourceLabel(id:id)
                                    Spacer()
                                    if scope==id || scope=="all" {Image(systemName:"checkmark.circle.fill").foregroundColor(accent)}
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    } header:{Text("可搜索的平台")} footer:{
                        Text("点平台可单独搜索，顶部菜单可切回全部平台。以访客身份访问，部分歌曲可能需要登录。")
                    }
                } else {
                    ForEach(lab.requests,id:\.self) { key in
                        ResultGroup(id:key,selection:$selection)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("MusicCore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.navigationBarTrailing){
                    Button { lab.tab=2 } label: {
                        if let r=lab.report {
                            HStack(spacing:4){Image(systemName:"waveform");Text("\(r.count)/6").monospacedDigit()}
                                .font(.caption.weight(.bold))
                        } else {Image(systemName:"waveform.path.ecg")}
                    }.accessibilityLabel("查看诊断")
                }
            }
            .sheet(item:$selection){ item in Detail(item:item).environmentObject(lab) }
            .onDisappear {typing=false}
        }
    }
    private var searchBox:some View {
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:10) {
                Image(systemName:"waveform").foregroundStyle(glow).font(.title3.bold())
                Text("多平台搜歌").font(.headline).foregroundColor(.white)
                Spacer()
                Menu {
                    Picker("搜索范围",selection:$scope){
                        Text("全部平台").tag("all")
                        ForEach(sourceOrder,id:\.self){id in Text(sourceNames[id] ?? id).tag(id)}
                    }
                } label:{
                    HStack(spacing:5) {
                        Text(sourceNames[scope] ?? "全部平台").lineLimit(1)
                        Image(systemName:"chevron.down").font(.caption)
                    }.font(.subheadline.weight(.medium)).foregroundColor(glow).frame(minHeight:32)
                }.disabled(!lab.pending.isEmpty)
            }
            HStack(spacing:10) {
                TextField("歌名、歌手或版本",text:$word)
                    .font(.body).foregroundStyle(Color.white)
                    .colorScheme(.dark).focused($typing)
                    .submitLabel(.search).onSubmit(submit)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !word.isEmpty {
                    Button {word="";typing=true} label:{
                        Image(systemName:"xmark.circle.fill").foregroundColor(.white.opacity(0.55))
                    }.buttonStyle(.plain)
                }
                Button(action:submit){
                    Image(systemName:"magnifyingglass").font(.body.bold()).foregroundColor(ink)
                        .frame(width:44,height:44).background(glow,in:RoundedRectangle(cornerRadius:13))
                }.buttonStyle(.plain).disabled(!canSearch).opacity(canSearch ? 1 : 0.62).accessibilityLabel("搜索")
            }.padding(.leading,14).padding(.trailing,5).padding(.vertical,5)
                .background(.white.opacity(0.11),in:RoundedRectangle(cornerRadius:17))
        }.padding(18).background(LinearGradient(colors:[ink,Color(red:0.04,green:0.22,blue:0.27)],startPoint:.topLeading,endPoint:.bottomTrailing))
    }
}

private struct SourceLabel:View {
    let id:String
    var body:some View {
        HStack(spacing:9) {
            Circle().fill(tones[id] ?? accent).frame(width:9,height:9)
            Text(sourceNames[id] ?? id).foregroundStyle(.primary)
        }
    }
}
private struct ResultGroup:View {
    @EnvironmentObject private var lab:Lab
    let id:String
    @Binding var selection:Selection?
    var body:some View {
        Section {
            if let a=lab.answers[id] {
                if a.songs.isEmpty {
                    Text(a.status=="ok" ? "未找到歌曲" : explain(a.status)).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(a.songs.enumerated()),id:\.offset){ _,song in
                        Button {selection=Selection(source:id,track:song)} label:{
                            HStack(spacing:12) {
                                VStack(alignment:.leading,spacing:4){
                                    Text(song.Title).lineLimit(2).multilineTextAlignment(.leading)
                                    Text([song.Artist,song.Album].filter{!$0.isEmpty}.joined(separator:" · "))
                                        .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(song.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Image(systemName:"arrow.down.circle").font(.title3).foregroundColor(accent)
                            }.contentShape(Rectangle()).padding(.vertical,4)
                        }.buttonStyle(.plain)
                    }
                }
            } else {
                HStack {ProgressView().controlSize(.small);Text("搜索中…").foregroundStyle(.secondary)}
            }
        } header:{
            HStack {
                SourceLabel(id:id)
                Spacer()
                if let a=lab.answers[id] {Text(String(format:"%.2f s",a.elapsed)).monospacedDigit()}
            }.textCase(nil)
        }
    }
}

private struct Detail:View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lab:Lab
    @StateObject private var scan=Offers()
    @State private var pass=0
    let item:Selection
    var body:some View{
        NavigationStack {
            List {
                Section {
                    VStack(alignment:.leading,spacing:7) {
                        SourceLabel(id:item.source).font(.subheadline)
                        Text(item.track.Title).font(.title3.bold())
                        if !item.track.Artist.isEmpty {Text(item.track.Artist)}
                        Text([item.track.Album,item.track.time].filter{!$0.isEmpty}.joined(separator:" · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical,6)
                }
                Section {
                    if scan.choices.isEmpty && scan.checking {
                        HStack { ProgressView();Text("正在检查音频地址…").foregroundStyle(.secondary) }
                    }
                    if scan.failed {Text("暂无可直接保存的完整音频").foregroundStyle(.secondary)}
                    ForEach(scan.choices){ o in
                        Button {
                            lab.download(item,o)
                            dismiss()
                            lab.tab=1
                        } label:{
                            HStack {
                                VStack(alignment:.leading,spacing:5) {
                                    Text(o.title).font(.headline)
                                    Text(o.summary).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Label("下载",systemImage:"arrow.down.to.line").foregroundColor(accent).font(.subheadline.weight(.medium))
                            }.contentShape(Rectangle()).padding(.vertical,5)
                        }.buttonStyle(.plain).disabled(lab.active)
                    }
                    if lab.active {Text("请等待当前下载结束。").font(.footnote)}
                } header:{
                    HStack {Text("可用音质");Spacer();if scan.checking && !scan.choices.isEmpty {ProgressView().controlSize(.small)}}
                } footer:{
                    Text("相同文件会合并。音质根据文件头与估算码率显示，完整性将在下载后校验。请仅保存允许下载的内容。")
                }
                Section("检测详情") {
                    ForEach(scan.order,id:\.self){ grade in
                        if let text=scan.checked[grade] {
                            LabeledContent(item.source=="kugou" ? "访客音质" : qualityNames[grade] ?? grade,value:text)
                                .font(.subheadline)
                        }
                    }
                    Button {pass+=1} label:{ Label("重新检测",systemImage:"arrow.clockwise") }.disabled(scan.checking)
                }
            }
            .navigationTitle("选择音质").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            .task(id:pass) { await scan.inspect(item,lab:lab) }
        }.tint(accent)
    }
}
