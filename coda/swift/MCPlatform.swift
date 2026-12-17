// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import MusicCore

enum MCSite: String, CaseIterable, Codable, Identifiable, Sendable {
    case kugou, netease, bilibili, kuwo, qqmusic, soda
    var id: String { rawValue }
    var provider: MusicProvider { MusicProvider(rawValue: "mc." + rawValue)! }
    static func site(_ provider: MusicProvider) -> Self? { allCases.first { $0.provider == provider } }
    static func loginCapable(_ provider: MusicProvider) -> Bool { site(provider)?.supportsQR ?? true }
    var supportsQR: Bool { self == .kugou || self == .netease || self == .bilibili }
    var short: String {
        switch self {
        case .kugou: return "酷狗"
        case .netease: return "网易云"
        case .bilibili: return "B站"
        case .kuwo: return "酷我"
        case .qqmusic: return "QQ"
        case .soda: return "汽水"
        }
    }
    var name: String {
        switch self {
        case .bilibili: return "哔哩哔哩"
        case .qqmusic: return "QQ 音乐"
        default: return short + "音乐"
        }
    }
    var scanApp: String { self == .kugou ? "酷狗概念版" : name }
    var palette: [UInt32] {
        switch self {
        case .kugou: return [0x166ADA,0x3592F2,0x1646BC,0x52BCF7]
        case .netease: return [0xD8333E,0xE64D59,0xBD1B37,0xF79080]
        case .bilibili: return [0xD55587,0xF887B0,0xA1376D,0xF3A5BE]
        case .kuwo: return [0xC08A18,0xEBB638,0x99570B,0xFFD562]
        case .qqmusic: return [0x179E69,0x2FB774,0x05704D,0x59CF8A]
        case .soda: return [0x227C80,0x3F9693,0x16454D,0x44BBAB]
        }
    }
    @MainActor static var enabled: [Self] {
        AggregateMode.shared.browsingProviders.compactMap { site($0) }
    }
}

struct MCError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    static func describe(_ code: String) -> String {
        switch code {
        case "auth": return "请在设置中登录该平台，或重新扫码"
        case "verify": return "平台要求设备验证，请在官方 App 中检查"
        case "preview": return "只有试听片段或文件不完整"
        case "protected": return "此音频需要平台专用下载流程"
        case "limit", "http429": return "请求过于频繁，请稍后再试"
        case "timeout": return "平台响应超时"
        case "duration": return "缺少有效的歌曲时长"
        case "format": return "无法识别音频格式"
        case "changed", "size", "checksum": return "下载内容有变化，请重新选择音质"
        case "expired", "http403", "http410": return "链接失效或无权限，请重新查询"
        case "network": return "平台未返回有效结果，请检查网络或登录状态"
        case "storage": return "无法写入下载文件，请检查可用空间"
        case "canceled", "cancelled": return "操作已取消"
        case "failed": return "登录未完成，请刷新二维码"
        default: return "当前平台暂时不可用或账号没有此音质权限"
        }
    }
}

struct MCHit: Decodable, Sendable {
    let ID, Title, Artist, Album: String
    let Cover: String?
    let Seconds: Int64

    func song(_ site: MCSite) -> ProviderSong {
        let image = Cover.flatMap(URL.init(string:))
        return ProviderSong(id: Int(ID) ?? 0, name: Title, artists: Artist, album: Album,
                            coverURL: image?.scheme == "https" ? image : nil, duration: Double(Seconds),
                            reference: .plugin(site.provider, [PluginData.handleKey: .string(ID)]))
    }
}

struct MCRecording: Sendable, Codable {
    let site: MCSite
    let key: String
    let seconds: Int64
}

struct MCOffer: Decodable, Sendable {
    let Status, Ticket, Prefix, Format, Quality: String
    let Size, Seconds: Int64
    let Rate, Bits, Kbps: Int
    var fingerprint: String { "\(Prefix)-\(Size)" }
    var quality: AudioQuality {
        switch Quality {
        case "hires": return .hires
        case "lossless": return .lossless
        case "high": return .exhigh
        default: return .standard
        }
    }
    var title: String {
        let grade = quality == .exhigh ? "高品质" : quality.displayName
        return "\(grade) · \(Format.uppercased())"
    }
    var details: String {
        var text: [String] = []
        if Bits > 0 && Rate > 0 { text.append("\(Bits) bit · \(Double(Rate)/1000) kHz") }
        else if Kbps > 0 { text.append("约 \(Kbps) kbps") }
        if Size > 0 { text.append(ByteCountFormatter.string(fromByteCount: Size, countStyle: .file)) }
        return text.joined(separator: " · ")
    }
    func url() throws -> URL {
        guard let url = URL(string: ProbeStream(Ticket)), url.scheme == "https", url.host != nil else {
            throw MCError(MCError.describe("expired"))
        }
        return url
    }
}

enum MCBridge {
    private struct Results: Decodable, Sendable { let Status: String; let Songs: [MCHit]? }
    static func read<T: Decodable & Sendable>(_ type: T.Type, _ call: @escaping @Sendable () -> String) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try JSONDecoder().decode(type, from: Data(call().utf8))) }
                catch { continuation.resume(throwing: MCError("无法读取平台响应")) }
            }
        }
    }

    static func search(_ site: MCSite, _ word: String) async throws -> [MCHit] {
        let stamp = ProbeSessionVersion(site.rawValue)
        let result = try await read(Results.self) { ProbeSearch(site.rawValue, word) }
        try Task.checkCancellation()
        guard stamp == ProbeSessionVersion(site.rawValue) else { throw CancellationError() }
        guard result.Status == "ok" else { throw MCError(MCError.describe(result.Status)) }
        var keys = Set<String>()
        return (result.Songs ?? []).filter { !$0.ID.isEmpty && keys.insert($0.ID).inserted }
    }

    static func recording(_ query: AudioSourceQuery, on site: MCSite) async throws -> MCRecording {
        if query.origin == site.provider,
           let key = query.reference?.pluginData?[PluginData.handleKey]?.string, !key.isEmpty {
            return MCRecording(site: site, key: key, seconds: Int64(query.durationMS / 1000))
        }
        let choices = try await search(site, query.keyword).map { hit in
            AudioSourceCandidate(title: hit.Title, artist: hit.Artist, album: hit.Album, durationMS: Int(hit.Seconds)*1000,
                                 payload: MCRecording(site: site, key: hit.ID, seconds: hit.Seconds))
        }
        guard let same = AudioSourceTrackMatcher.best(query, in: choices) else { throw AudioSourceMiss.noMatch }
        return same
    }

    static func requested(_ quality: AudioQuality) -> String {
        switch AudioSourceTiers.basic(quality) {
        case .standard: return "standard"
        case .higher, .exhigh: return "high"
        case .lossless: return "lossless"
        default: return "hires"
        }
    }

    static func inspect(_ song: MCRecording, _ tier: String) async throws -> MCOffer {
        let result = try await read(MCOffer.self) { ProbeInspect(song.site.rawValue, song.key, tier, song.seconds) }
        try Task.checkCancellation()
        guard result.Status == "ok", !result.Ticket.isEmpty else { throw MCError(MCError.describe(result.Status)) }
        return result
    }

    @MainActor static func tiers(_ site: MCSite) -> [String] {
        if site == .kugou && !MCAccounts.shared.saved.contains(site) { return ["hires"] }
        if site == .bilibili { return ["lossless", "high", "standard"] }
        return ["hires", "lossless", "high", "standard"]
    }

    static func options(_ song: MCRecording) async throws -> [AudioQualityOption] {
        var seen = Set<AudioQuality>()
        var options: [AudioQualityOption] = []
        var failure: Error = AudioSourceMiss.noMatch
        for requested in await tiers(song.site) {
            try Task.checkCancellation()
            do {
                let offer = try await inspect(song, requested)
                if seen.insert(offer.quality).inserted {
                    options.append(.init(quality: offer.quality, title: offer.title))
                }
            } catch { failure = error }
        }
        if options.isEmpty { throw failure }
        return options
    }
}

struct MCSource: AudioSource {
    let site: MCSite
    var id: AudioSourceID { .init(rawValue: site.provider.rawValue) }
    func isAvailable() async -> Bool { await MCSite.enabled.contains(site) }
    func isSignedIn() async -> Bool { await MCAccounts.shared.saved.contains(site) }
    func resolve(_ query: AudioSourceQuery, quality: AudioQuality) async throws -> AudioSourceStream? {
        let song = try await MCBridge.recording(query, on: site)
        let offer = try await MCBridge.inspect(song, MCBridge.requested(quality))
        return .init(url: try offer.url(), quality: offer.quality, bitrate: offer.Kbps * 1000, title: offer.title)
    }
    func qualityOptions(_ query: AudioSourceQuery) async throws -> [AudioQualityOption] {
        let song = try await MCBridge.recording(query, on: site)
        return try await MCBridge.options(song)
    }
}

@MainActor
final class MCPlatform: MusicPlatform, PlatformSearching, PlatformPlayback, PlatformAudioQualities {
    let site: MCSite
    nonisolated let descriptor: PlatformDescriptor
    init(_ site: MCSite) {
        self.site = site
        var endpoints: [MusicServiceFeature: PlatformEndpoint] = [
            .searchSongs: .init("MusicCore.search"), .playback: .init("MusicCore.stream"),
            .audioQualities: .init("MusicCore.inspect")]
        if site.supportsQR { endpoints[.login] = .init("MusicCore.qr") }
        var info = PlatformDescriptor(provider: site.provider, name: site.name + " · MC",
                                      shortName: site.short, palette: site.palette, endpoints: endpoints)
        info.audioSource = MCSource(site: site)
        info.sessionFingerprint = { "local-\(ProbeSessionVersion(site.rawValue))" }
        descriptor = info
    }

    static func install() {
        let aggregate = AggregateMode.shared
        for site in MCSite.allCases {
            PlatformRegistry.register(MCPlatform(site))
            let key = "mc.v1.initialized." + site.rawValue
            if !UserDefaults.standard.bool(forKey: key) {
                if !aggregate.isUsingGuest(site.provider) { aggregate.toggleGuest(site.provider) }
                UserDefaults.standard.set(true, forKey: key)
            }
        }
        MCAccounts.shared.restore()
    }

    // The login belongs to the native audio adapter. It grants no Coda cloud
    // library and provides no account record to export or sync.
    func makeQRLogin() -> PlatformQRLogin? { site.supportsQR ? MCLogin(site) : nil }
    var hasSession: Bool { false }
    func sessionUserID(among saved: [MusicAccount]) -> String { "" }
    var activeUserID: String { "" }
    var sessionCredentials: [String: String] { [:] }
    var sessionProfile: PlatformProfile? { nil }
    func restoreSession(_ account: MusicAccount) throws { throw MusicProviderError.unsupported }
    func clearSession() throws {}
    func identify(credentials: [String: String], nickname: String, readsProfile: Bool) async throws -> PlatformProfile {
        throw MusicProviderError.unsupported
    }
    func acceptsImported(_ account: MusicAccount) -> Bool { false }
    func validity(of account: MusicAccount) async throws -> MusicAccountValidity { throw MusicProviderError.unsupported }
    func membership(of account: MusicAccount) async throws -> (MusicMembership, PlatformProfile?) {
        throw MusicProviderError.unsupported
    }

    func search(_ keyword: String, kind: SearchKind, limit: Int, offset: Int) async throws -> SearchPage {
        guard kind == .songs else { throw MusicProviderError.unsupported }
        let hits = try await MCBridge.search(site, keyword)
        let store = PlatformCatalogStore.shared
        await store.prepareCatalog()
        try Task.checkCancellation()
        let page = hits.dropFirst(max(0, offset)).prefix(max(0, limit)).map { $0.song(site) }
        return .init(songs: try store.tracks(page), albums: nil, artists: nil, playlists: nil,
                     songCount: hits.count, albumCount: nil, artistCount: nil, playlistCount: nil)
    }

    private func recording(_ song: ProviderSong) -> MCRecording {
        MCRecording(site: site, key: song.platformHandle, seconds: Int64(song.duration))
    }
    func stream(for song: ProviderSong, quality: ProviderAudioQuality, level: String, single: Bool) async throws -> PlatformStream {
        do {
            let wanted = AudioQuality(rawValue: level) ?? .hires
            let value = try await MCBridge.inspect(recording(song), MCBridge.requested(wanted))
            return .init(url: try value.url().absoluteString, durationMS: Int(value.Seconds)*1000,
                         bitrate: value.Kbps*1000, size: Int(value.Size), format: value.Format, level: value.quality.rawValue)
        } catch {
            if single { throw error }
            return .init(url: nil)
        }
    }
    func qualityOptions(for song: ProviderSong, id: Int) async throws -> [AudioQualityOption] {
        try await MCBridge.options(recording(song))
    }
}
#endif
