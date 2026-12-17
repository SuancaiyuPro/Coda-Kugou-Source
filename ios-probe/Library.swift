// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AVFoundation

struct FilesView:View {
    @EnvironmentObject private var lab:Lab
    @Environment(\.scenePhase) private var scene
    @State private var pendingRemoval:URL?
    @State private var player:AVPlayer?
    @State private var now:URL?
    var body:some View {
        NavigationStack {
            List {
                if let task=lab.transfer {
                    Section(lab.active ? "正在下载" : "最近任务"){
                        VStack(alignment:.leading,spacing:10){
                            Text(task.name).font(.headline)
                            if lab.active && task.total>0 && task.state=="running" {
                                ProgressView(value:min(Double(task.current)/Double(task.total),1))
                            } else if lab.active { ProgressView() }
                            HStack {
                                Text(task.detail).font(.subheadline.monospacedDigit())
                                    .foregroundStyle(task.state=="ok" || lab.active ? Color.secondary : Color.orange)
                                Spacer()
                                if lab.active {
                                    Button("取消",role:.destructive){lab.cancel()}.buttonStyle(.borderless)
                                        .disabled(task.state=="canceling")
                                }
                            }
                        }.padding(.vertical,6)
                    }
                }
                Section {
                    if let error=lab.storageError {Text(error).foregroundColor(.red)}
                    if lab.files.isEmpty {
                        VStack(spacing:14){
                            Image(systemName:"music.note.list").font(.system(size:36)).foregroundStyle(.secondary)
                            Text("还没有下载").font(.headline)
                            Text("搜索歌曲后，点选可用音质进行下载。").font(.subheadline).foregroundStyle(.secondary)
                            Button("去搜索"){lab.tab=0}.buttonStyle(.bordered)
                        }.frame(maxWidth:.infinity).padding(.vertical,28)
                    }
                    ForEach(lab.files,id:\.self){file in row(file)}
                } header:{Text("已下载 · \(lab.files.count)")} footer:{
                    Text("可在「文件」› 我的 iPhone › MusicCore › 下载 中查看。下载时请保持 App 在前台。")
                }
            }.navigationTitle("下载")
                .refreshable {lab.reload()}
                .onAppear{lab.reload()}
                .onChange(of:scene){v in if v == .active {lab.reload()}}
                .onDisappear {stop()}
                .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime)){_ in stop()}
                .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemFailedToPlayToEndTime)){_ in
                    stop(); lab.storageError="无法播放此文件"
                }
                .alert("删除已下载的文件？",isPresented:Binding(get:{pendingRemoval != nil},set:{if !$0{pendingRemoval=nil}}),presenting:pendingRemoval){file in
                    Button("取消",role:.cancel){}
                    Button("删除",role:.destructive){ if now==file{stop()};lab.remove(file) }
                } message:{ file in Text(file.lastPathComponent) }
        }
    }
    private func stop(){player?.pause();player=nil;now=nil}
    private func row(_ file:URL)->some View{
        let size=(try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        return HStack(spacing:10){
            Button {
                if now==file {stop()} else {
                    stop()
                    try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.default)
                    player=AVPlayer(url:file);now=file;player?.play()
                }
            } label:{
                Image(systemName:now==file ? "stop.circle.fill" : "play.circle.fill").font(.title)
            }.buttonStyle(.borderless).accessibilityLabel(now==file ? "停止":"播放")
            VStack(alignment:.leading,spacing:5){
                Text(file.deletingPathExtension().lastPathComponent).lineLimit(2)
                Text(file.pathExtension.uppercased()+" · "+bytesText(Int64(size))).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ShareLink(item:file){Image(systemName:"square.and.arrow.up").frame(width:35,height:40)}
                .buttonStyle(.borderless).accessibilityLabel("分享音频")
        }.padding(.vertical,5)
            .swipeActions(allowsFullSwipe:false) {
                Button("删除",role:.destructive){pendingRemoval=file}
            }
    }
}

struct Diagnostics:View {
    @EnvironmentObject private var lab:Lab
    @State private var confirmClear=false
    var body:some View{
        NavigationStack {
            List {
                Section {
                    if let r=lab.report {
                        LabeledContent("Swift 与 Go",value:"\(r.count)/6 通过")
                        ForEach(r.Checks){row in
                            HStack {
                                Image(systemName:row.Passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(row.Passed ? Color.teal : Color.orange)
                                Text(row.label)
                                Spacer()
                                Text(row.Passed ? "通过":"失败").foregroundStyle(.secondary)
                            }
                        }
                        Text("\(r.System) / \(r.CPU) · \(r.Compiler)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    } else if lab.probing {ProgressView()} else {Text("内核返回值无效")}
                    Button {lab.check()} label:{Label("重新自检",systemImage:"arrow.clockwise")}.disabled(lab.probing)
                } header:{Text("离线自检")} footer:{Text("自检只验证本机通信与链接识别。联网结果请看下方记录。")}
                Section {
                    ShareLink(item:lab.summary){Label("分享测试报告",systemImage:"square.and.arrow.up")}
                    Button("清空本机记录",role:.destructive){confirmClear=true}
                } footer:{Text("保留最近 90 条操作记录。分享报告不会包含歌名、搜索词或音频地址。")}
                Section("最近记录") {
                    ForEach(Array(lab.history.reversed().enumerated()),id:\.offset){_,entry in
                        Text(entry).font(.footnote.monospacedDigit()).textSelection(.enabled)
                    }
                }
                Section { LabeledContent("MusicCore",value:"0.2.0 · 05df3b4") }
            }.navigationTitle("诊断")
                .alert("清空本机诊断记录？",isPresented:$confirmClear) {
                    Button("取消",role:.cancel){}
                    Button("清空",role:.destructive){lab.clear()}
                }
        }
    }
}
