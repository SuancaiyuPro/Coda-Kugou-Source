// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Combine

@MainActor
final class MCCollectionOptions: ObservableObject {
    static let shared = MCCollectionOptions()
    @Published var mergedCollectionEnabled = true
    @Published var mergedCollectionIncludeAllLiked = UserDefaults.standard.object(forKey: "mc.likes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mergedCollectionIncludeAllLiked, forKey: "mc.likes") }
    }
    @Published var mergedCollectionDedupSameSong = UserDefaults.standard.object(forKey: "mc.dedup") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mergedCollectionDedupSameSong, forKey: "mc.dedup") }
    }
    @Published var mergedCollectionSortModeRaw = UserDefaults.standard.string(forKey: "mc.sort") ?? "interleaved" {
        didSet { UserDefaults.standard.set(mergedCollectionSortModeRaw, forKey: "mc.sort") }
    }
}

#if os(iOS)
import UIKit

struct MCExperienceSection: View {
    @State private var previewOpen = false
    @AppStorage("mc.collapse") private var collapse = true
    @AppStorage("mc.lowPower") private var save = false
    @AppStorage("mc.ripple") private var ripple = true
    @AppStorage("mc.strength") private var strength = 25.0
    @AppStorage("mc.duration") private var duration = 2.0
    @AppStorage("mc.density") private var density = 20.0
    @AppStorage("mc.coverStyle") private var coverStyle = 1
    @AppStorage("mc.feather") private var feather = 100.0
    var body: some View {
        Section {
            if #available(iOS 26, *) {
                Toggle("向下滚动时收起底栏", isOn: $collapse)
            }
            Toggle("节能动画", isOn: $save)
            Toggle("切歌时显示水波纹", isOn: $ripple)
            if ripple {
                Picker("水波纹风格", selection: $coverStyle) {
                    Text("轻柔涟漪").tag(0)
                    Text("真实水滴").tag(1)
                    Text("液态玻璃").tag(2)
                }.pickerStyle(.menu)
                Button { previewOpen = true } label: {
                    Label("预览并调节", systemImage: "play.rectangle")
                }
                .disabled(save)
                .sheet(isPresented: $previewOpen) {
                    MCCoverStudio(style: coverStyle, strength: strength, duration: duration,
                                  density: density, feather: feather) { mode, gain, time, count, softness in
                        coverStyle = mode
                        strength = gain
                        duration = time
                        density = count
                        feather = softness
                    }
                }
                DisclosureGroup("水波纹参数") {
                    control("强度", $strength, 5...60)
                    control("时长（秒）", $duration, 0.6...4)
                    control("密度", $density, 5...45)
                    control("柔和度", $feather, 20...240)
                    Button("恢复默认参数") {
                        strength = 25
                        duration = 2
                        density = 20
                        feather = 100
                        coverStyle = 1
                    }
                }
            }
        } header: { Text("播放动效") } footer: {
            Text("帧率随屏幕和设备状态调整。节能动画和系统减少动态效果会关闭水波纹。")
        }
    }
    private func control(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack {
            LabeledContent(name, value: String(format: "%.1f", value.wrappedValue))
            Slider(value: value, in: range).accessibilityLabel(Text(name))
        }
    }
}


private struct MCCoverStudio: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @State var style: Int
    @State var strength: Double
    @State var duration: Double
    @State var density: Double
    @State var feather: Double
    let apply: (Int, Double, Double, Double, Double) -> Void
    @State private var night = false
    @State private var effect: RippleCoverTransition?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    init(style: Int, strength: Double, duration: Double, density: Double, feather: Double,
         apply: @escaping (Int, Double, Double, Double, Double) -> Void) {
        _style = State(initialValue: style)
        _strength = State(initialValue: strength)
        _duration = State(initialValue: duration)
        _density = State(initialValue: density)
        _feather = State(initialValue: feather)
        self.apply = apply
    }

    private var available: Bool { !reduced && !lowPower && scene == .active }

    @MainActor private func replay() {
        guard available else { return }
        let covers = Self.covers
        effect = RippleCoverTransition(fromImage: covers[night ? 1 : 0],
            toImage: covers[night ? 0 : 1], sourceKey: nil, toTrackID: night ? 0 : 1,
            tuning: .init(rippleDuration: duration, rippleAmplitude: strength,
                          rippleFrequency: density, revealFeather: CGFloat(feather),
                          coverStyle: Float(style)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Button(action: replay) {
                        Image(uiImage: Self.covers[night ? 1 : 0]).resizable()
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if let effect, available {
                                    RippleCoverTransitionView(transition: effect)
                                        .id(effect.id).allowsHitTesting(false)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                    }
                    .buttonStyle(.plain).frame(maxWidth: 248)
                    .disabled(!available).accessibilityLabel("重播封面转场")
                    Text(available ? "轻点封面重播 · 不影响当前播放" : "减少动态效果或低电量模式已暂停预览")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("风格", selection: $style) {
                        Text("轻柔涟漪").tag(0)
                        Text("真实水滴").tag(1)
                        Text("液态玻璃").tag(2)
                    }.pickerStyle(.segmented).onChange(of: style) { _ in replay() }
                    slider("强度", $strength, 5...60)
                    slider("时长（秒）", $duration, 0.6...4)
                    slider("密度", $density, 5...45)
                    slider("柔和度", $feather, 20...240)
                }.padding()
            }
            .navigationTitle("封面动效预览").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        apply(style, strength, duration, density, feather)
                        dismiss()
                    }
                }
            }
        }
        .onAppear { replay() }
        .onChange(of: available) { active in if !active { effect = nil } }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .task(id: effect?.id) {
            guard let current = effect else { return }
            do { try await Task.sleep(nanoseconds: UInt64((current.tuning.rippleDuration + 0.15) * 1e9)) }
            catch { return }
            guard !Task.isCancelled, current.id == effect?.id else { return }
            night = current.toTrackID == 1
            effect = nil
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(spacing: 2) {
            LabeledContent(title, value: String(format: "%.1f", value.wrappedValue))
                .font(.subheadline.monospacedDigit())
            Slider(value: value, in: range, onEditingChanged: { dragging in
                if !dragging { replay() }
            }).accessibilityLabel(Text(title))
        }
    }

    @MainActor private static let covers: [UIImage] = [false, true].map { moon in
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 640, height: 640), format: format).image { ctx in
            let c = ctx.cgContext
            func ink(_ rgb: Int) -> UIColor {
                UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                        blue: CGFloat(rgb & 255) / 255, alpha: 1)
            }
            let palette = moon ? [0x101231,0x5649AC,0x77EEE7] : [0xB82457,0xFF785A,0xFFDE91]
            let colors = palette.map { ink($0).cgColor } as CFArray
            if let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 420), options: .drawsAfterEndLocation)
            }
            let x: CGFloat = moon ? 410 : 246
            c.setFillColor(ink(moon ? 0xE5FFFE : 0xFFE7AA).cgColor)
            c.fillEllipse(in: CGRect(x: x-115, y: moon ? 131 : 212, width: 230, height: 230))
            for row in 0..<48 {
                let y = CGFloat(338 + row * 7)
                let offset = CGFloat(row) * 0.22 + (moon ? 1 : 4)
                c.beginPath()
                for k in stride(from: 0, through: 640, by: 4) {
                    let u = CGFloat(k)
                    let v = y + 30 * sin(u/103 + offset) + 9 * sin(u/39 - offset)
                    if k == 0 { c.move(to: CGPoint(x: u,y: v)) }
                    else { c.addLine(to: CGPoint(x: u,y: v)) }
                }
                c.addLine(to: CGPoint(x: 640,y: 760))
                c.addLine(to: CGPoint(x: 0,y: 760))
                c.closePath()
                c.setFillColor(ink(moon ? 0x111B46 : 0x581E40).cgColor)
                c.setStrokeColor(ink(palette[2]).withAlphaComponent(0.75).cgColor)
                c.setLineWidth(1.6)
                c.drawPath(using: .fillStroke)
            }
            let title = moon ? "NOCTURNE" : "DAYBREAK"
            (title as NSString).draw(at: CGPoint(x: 40,y: 38), withAttributes: [
                .font: UIFont.systemFont(ofSize: 30, weight: .bold), .kern: 7, .foregroundColor: UIColor.white])
        }
    }
}

struct MCRippleLayer: View {
    let image: UIImage?
    let trackID: Int?
    let url: URL?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @AppStorage("mc.ripple") private var enabled = true
    @AppStorage("mc.lowPower") private var save = false
    @AppStorage("mc.strength") private var strength = 25.0
    @AppStorage("mc.duration") private var duration = 2.0
    @AppStorage("mc.density") private var density = 20.0
    @AppStorage("mc.coverStyle") private var coverStyle = 1
    @AppStorage("mc.feather") private var feather = 100.0
    private struct Request: Equatable {
        let url: URL?
        let track: Int?
        let imageID: ObjectIdentifier?
        let animated: Bool
    }
    @State private var previous: UIImage?
    @State private var previousURL: URL?
    @State private var transition: RippleCoverTransition?
    var body: some View {
        let animate = enabled && !save && !reduced && scene == .active
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
        let request = Request(url: url, track: trackID,
                              imageID: image.map { ObjectIdentifier($0) }, animated: animate)
        ZStack {
            if animate, url != nil, let previous, previousURL != url {
                GeometryReader { proxy in
                    Image(uiImage: previous).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                }
                if let transition, transition.toImage === image, transition.toTrackID == trackID {
                    RippleCoverTransitionView(transition: transition).id(transition.id)
                }
            }
        }
        .transaction { $0.animation = nil }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: request) {
            guard !Task.isCancelled else { return }
            transition = nil
            guard let url, let trackID else {
                previous = image
                previousURL = self.url
                return
            }
            guard let image else {
                // Never leave an obsolete cover in place on a failed download.
                do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                previous = nil
                previousURL = nil
                return
            }
            if animate, let old = previous, previousURL != url, old !== image {
                let seconds = min(max(duration, 0.6), 4.0)
                let effect = RippleCoverTransition(fromImage: old, toImage: image,
                    sourceKey: nil, toTrackID: trackID, tuning: .init(rippleDuration: seconds,
                    rippleAmplitude: strength, rippleFrequency: density, revealFeather: CGFloat(feather), coverStyle: Float(coverStyle)))
                transition = effect
                do { try await Task.sleep(nanoseconds: UInt64((seconds + 0.15) * 1e9)) }
                catch { return }
                guard !Task.isCancelled, transition?.id == effect.id else { return }
            }
            previous = image
            previousURL = url
            transition = nil
        }
    }
}

struct MCCollectionButton: View {
    @State private var shown = false
    var body: some View {
        Button { shown = true } label: {
            HStack {
                Label("全平台收藏", systemImage: "heart.square.fill")
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding()
        }.background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .sheet(isPresented: $shown) { MCCollectionPage() }
    }
}

private struct MCCollectionPage: View {
    @ObservedObject private var store = MergedCollectionStore.shared
    @ObservedObject private var options = MCCollectionOptions.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var filtered: [Track] {
        query.isEmpty ? store.tracks : store.tracks.filter {
            ($0.name + " " + $0.artistNames + " " + $0.provider.name).localizedCaseInsensitiveContains(query)
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    DisclosureGroup("管理来源与排序") {
                        Toggle("包含所有喜欢的歌曲", isOn: $options.mergedCollectionIncludeAllLiked)
                        Toggle("合并同名同歌手歌曲", isOn: $options.mergedCollectionDedupSameSong)
                        Picker("排序", selection: $options.mergedCollectionSortModeRaw) {
                            ForEach(MergedCollectionSortMode.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        ForEach(store.availablePlaylistsByProvider(), id: \.provider) { group in
                            DisclosureGroup(group.provider.name) {
                                ForEach(group.playlists) { ref in
                                    Button { store.togglePlaylist(ref) } label: {
                                        Label(ref.name, systemImage: store.isSelected(ref) ? "checkmark.circle.fill" : "circle")
                                    }
                                }
                            }
                        }
                        Button("仅保留各平台喜欢的歌曲") { store.resetToDefaultLikedOnly() }
                    }
                    if store.isSyncing { ProgressView("正在同步") }
                    if let error = store.lastError { Text(error).foregroundStyle(.secondary) }
                    if store.availablePlaylistsByProvider().isEmpty {
                        Text("请在 Coda 音乐账号中登录并启用平台，等待歌单加载后下拉刷新。")
                    }
                }
                Section(store.summaryLine) {
                    let list = filtered
                    ForEach(list.indices, id: \.self) { index in
                        let track = list[index]
                        Button {
                            PlayerService.shared.play(tracks: list, source: .none, startAt: track)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading) {
                                Text(track.name).foregroundStyle(.primary)
                                Text(track.artistNames + " · " + track.provider.name).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("全平台收藏")
            .toolbar { Button("完成") { dismiss() } }
            .searchable(text: $query, prompt: "歌曲、歌手或平台")
            .refreshable { await store.syncNow() }
            .task { await store.syncNow(force: false) }
        }
    }
}

struct MCRecognizeButton: View {
    @State private var shown = false
    var body: some View {
        Button { shown = true } label: { Label("听歌识曲", systemImage: "waveform.circle") }
            .sheet(isPresented: $shown) { MCRecognizePage() }
    }
}

private struct MCRecognizePage: View {
    @ObservedObject private var service = SongRecognitionService.shared
    @ObservedObject private var history = SongRecognitionHistoryStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var lyrics = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if case let .listening(elapsed, level, status) = service.phase {
                        ProgressView(value: min(1, max(0, Double(level))))
                        Text(status + " · " + String(Int(elapsed)) + " 秒")
                        Button("停止识别") { service.stop() }
                    } else {
                        Button { service.startListening() } label: {
                            Label("开始双引擎识曲", systemImage: "waveform")
                        }
                    }
                } footer: {
                    Text("开始后会暂停播放并使用麦克风。音频指纹会发送给 Shazam 和网易云，匹配结果会在各平台搜索。")
                }
                result
                Section("歌词检索") {
                    TextField("输入一句歌词", text: $lyrics).onSubmit {
                        if !lyrics.isEmpty { service.searchByLyricPhrase(lyrics) }
                    }
                }
                if !history.items.isEmpty {
                    Section("本机识曲记录") {
                        ForEach(history.items) { song in
                            candidate(song, [song]).swipeActions {
                                Button("删除", role: .destructive) { history.remove(song.id) }
                            }
                        }
                        Button("清空记录", role: .destructive) { history.clearAll() }
                    }
                }
            }
            .navigationTitle("听歌识曲")
            .toolbar { Button("完成") { dismiss() } }
            .onDisappear { service.stop() }
            .onChange(of: scene) { if $0 == .background { service.stop() } }
        }
    }
    @ViewBuilder private var result: some View {
        switch service.phase {
        case .matched(let primary, let alternatives, let hits):
            Section(primary.sourceEngine.rawValue) {
                Text(primary.title + " · " + primary.artist).bold()
                ForEach(alternatives) { song in candidate(song, [primary] + alternatives) }
                if service.isSearchingPlatforms { ProgressView("正在搜索平台") }
                ForEach(hits) { hit in
                    Button(hit.provider.name + " · " + hit.track.name + " · " + hit.track.artistNames) {
                        service.playHit(hit, in: hits)
                        dismiss()
                    }
                }
            }
        case .notFound(let text), .failed(let text): Text(text)
        default: EmptyView()
        }
    }
    private func candidate(_ song: RecognizedSong, _ all: [RecognizedSong]) -> some View {
        Button(song.title + " · " + song.artist + " · " + song.sourceEngine.rawValue) {
            service.selectAlternateCandidate(song, allCandidates: all)
        }
    }
}
#endif
