// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import MusicCore

enum MusicCoreSite: String, CaseIterable, Identifiable, Sendable {
    case kugou, netease, bilibili, kuwo, qqmusic, soda
    var id: String { rawValue }

    init?(code: String) {
        guard let site = Self.allCases.first(where: { $0.code == code }) else { return nil }
        self = site
    }

    var code: String {
        switch self {
        case .kugou: return "kg"
        case .netease: return "wy"
        case .bilibili: return "bi"
        case .kuwo: return "kw"
        case .qqmusic: return "tx"
        case .soda: return "qs"
        }
    }

    var name: String {
        switch self {
        case .kugou: return "酷狗音乐"
        case .netease: return "网易云音乐"
        case .bilibili: return "哔哩哔哩"
        case .kuwo: return "酷我音乐"
        case .qqmusic: return "QQ 音乐"
        case .soda: return "汽水音乐"
        }
    }

    var supportsQR: Bool { self == .kugou || self == .bilibili }
    var supportsLogin: Bool { supportsQR || self == .netease || self == .soda }
    var loginApp: String { self == .kugou ? "酷狗概念版" : name }

    var tokens: [String] {
        self == .bilibili ? ["128k", "320k", "flac"] : ["128k", "320k", "flac", "hires"]
    }

    func originalID(_ query: AudioSourceQuery) -> String? {
        let fields = query.reference?.pluginData
        let handle = fields?[PluginData.handleKey]?.string
        switch self {
        case .netease:
            guard query.origin == .netease,
                  let id = query.neteaseID ?? query.platformSongID ?? handle.flatMap(Int.init),
                  id > 0 else { return nil }
            return String(id)
        case .kugou:
            guard query.origin == .kugou,
                  let hash = query.kugou?.hash ?? fields?["kugouHash"]?.string ?? handle,
                  hash.utf8.count == 32, hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
            return hash.lowercased()
        case .qqmusic:
            guard query.origin == .qq,
                  let mid = query.qq?.mid ?? fields?["qqMid"]?.string ?? handle,
                  mid.utf8.count == 14, mid.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            return mid
        case .kuwo:
            return query.kuwoID
        case .soda:
            return query.qishuiID
        case .bilibili:
            return query.origin.rawValue == "bilibili" ? handle : nil
        }
    }
}

struct MusicCoreError: LocalizedError, Sendable {
    let text: String
    var transferFailure = false
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }

    init(status: String) {
        switch status {
        case "auth": self.init("请在自定义源管理中登录该平台")
        case "verify": self.init("平台需要设备验证，请在官方 App 检查账号")
        case "preview": self.init("该平台只提供试听片段或音频不完整")
        case "protected": self.init("该音频需要平台专用下载流程")
        case "limit", "http429": self.init("请求过于频繁，请稍后重试")
        case "timeout": self.init("平台响应超时")
        case "size", "checksum", "changed": self.init("音频有变化或校验失败，请重新查询")
        case "expired", "http403", "http410": self.init("请求已失效或账号无权限")
        case "storage": self.init("无法保存文件，请检查可用空间")
        case "sodaSearch": self.init("汽水搜索请求失败，请尝试直接从汽水歌曲页下载")
        case "sodaPlayer": self.init("汽水音质列表获取失败")
        case "sodaURL": self.init("汽水未返回播放信息地址，请检查登录和歌曲权限")
        case "sodaInfo": self.init("汽水歌曲信息获取失败")
        case "sodaProbe": self.init("汽水音频地址检测失败")
        case "sodaTransfer": self.init("MusicBot-Go 下载汽水音频失败")
        case "sodaLarge": self.init("本机汽水下载单曲上限为 160 MiB")
        case "sodaDecode": self.init("MusicBot-Go 无法处理该汽水音频，请重新登录或更换音质")
        case "network": self.init("平台未返回有效结果，请检查网络和登录状态")
        case "adapter": self.init("本机音源运行异常")
        default: self.init("平台暂未提供可用结果")
        }
    }
}

struct MusicCoreOffer: Decodable, Equatable, Sendable {
    let Status, Ticket, Prefix, Format, Quality: String
    let Size, Seconds: Int64
    let Kbps, Bits, Rate: Int
    let DownloadOnly: Bool
    var quality: AudioQuality {
        switch Quality {
        case "hires": return .hires
        case "lossless": return .lossless
        case "high": return .exhigh
        default: return .standard
        }
    }
    var format: OfflineAudioFormat? { OfflineAudioFormat(rawValue: Format) }
    var score: [Int] {
        MusicCoreRanking.score(rank: DownloadSourceSearch.rank(quality), bits: Bits, rate: Rate, kbps: Kbps)
    }
    var fingerprint: String? {
        guard !Prefix.isEmpty, Size > 0 else { return nil }
        return "\(Prefix)-\(Size)"
    }
}

enum MusicCoreSource {
    static let id = "local.musiccore"
    static let name = "MusicCore"
    static let sitePreference = "musiccore.enabledPlatforms"
    static let enablePreference = "musiccore.sourceEnabled"

    /// Recognizes the two Coda scripts this source replaces. User scripts
    /// with a different header or version keep their existing state.
    static func replaces(_ source: CustomSource) -> Bool {
        if source.name == "Coda 酷狗公开音源", source.version == "0.1.0" {
            return source.author == "Coda-Kugou-Source"
                && source.homepage == "https://github.com/SuancaiyuPro/Coda-Kugou-Source"
        }
        return source.name == "Coda MusicBot 酷狗"
            && source.version == "0.2.0"
            && source.summary == "使用自己的酷狗登录会话，返回通过检查的普通音频地址"
    }

    static func isFresh(_ offer: MusicCoreOffer) -> Bool {
        ProbeOfferAvailable(offer.Ticket)
    }

    static func enabledSites() -> Set<MusicCoreSite> {
        if let saved = UserDefaults.standard.stringArray(forKey: sitePreference) {
            return Set(saved.compactMap(MusicCoreSite.init(rawValue:)))
        }
        return Set(MusicCoreSite.allCases)
    }

    static func capabilities() -> LXScriptRuntime.Capabilities {
        Dictionary(uniqueKeysWithValues: enabledSites().map { ($0.code, $0.tokens) })
    }

    static func read<T: Decodable & Sendable>(_ call: @escaping @Sendable () -> String) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try JSONDecoder().decode(T.self, from: Data(call().utf8))) }
                catch { continuation.resume(throwing: MusicCoreError("无法读取音源响应")) }
            }
        }
    }

    static func tier(_ token: String) -> String {
        switch CustomSourcePin.quality(token: token) {
        case .standard: return "standard"
        case .higher, .exhigh: return "high"
        case .lossless: return "lossless"
        default: return "hires"
        }
    }

    static func ask(_ pin: CustomSourcePin, query: AudioSourceQuery, forDownload: Bool) async throws -> CustomSourceResults.Found {
        guard let site = MusicCoreSite(code: pin.platform) else { throw AudioSourceMiss.noMatch }
        let epoch = try await MusicCoreAccounts.shared.requestVersion(site)
        if forDownload {
            return try await MusicCoreRequests.shared.run(pin: pin, query: query, epoch: epoch) {
                try await resolve(pin, site: site, query: query, epoch: epoch, forDownload: true)
            }
        }
        return try await resolve(pin, site: site, query: query, epoch: epoch, forDownload: false)
    }

    private static func resolve(_ pin: CustomSourcePin, site: MusicCoreSite, query: AudioSourceQuery,
                                epoch: UInt64, forDownload: Bool) async throws -> CustomSourceResults.Found {
        let songID = try await MusicCoreSongMatches.shared.match(site, query: query, version: epoch, download: forDownload)
        let duration = Int64(query.durationMS / 1000)
        let tier = tier(pin.token)
        var offer: MusicCoreOffer = try await read {
            if forDownload && site == .netease && tier == "high" {
                return ProbeInspectDownload(site.rawValue, songID, tier, duration)
            }
            return ProbeInspect(site.rawValue, songID, tier, duration)
        }
        if forDownload, site == .soda, offer.Status == "preview" {
            offer = try await MusicCoreSoda.resolve(id: songID, tier: tier, duration: Int64(query.durationMS), version: epoch)
        }
        try Task.checkCancellation()
        guard try await MusicCoreAccounts.shared.requestVersion(site) == epoch else { throw CancellationError() }
        guard offer.Status == "ok" else { throw MusicCoreError(status: offer.Status) }
        if forDownload, offer.Size <= 0 || offer.format == nil { throw OfflineAudioError.invalidResource }
        let url: URL
        if offer.DownloadOnly, let ticketURL = URL(string: "musiccore-download://\(offer.Ticket)") {
            url = ticketURL
        } else if let mediaURL = URL(string: ProbeStream(offer.Ticket)), mediaURL.scheme == "https", mediaURL.host != nil {
            url = mediaURL
        } else {
            throw MusicCoreError(status: "expired")
        }
        let bitrate = offer.Kbps > 0 ? offer.Kbps * 1000 : nil
        let stream = AudioSourceStream(url: url, quality: offer.quality, bitrate: bitrate,
                                       title: offer.quality.displayName, pin: pin)
        return .init(stream: stream, byteCount: offer.Size > 0 ? offer.Size : nil,
                     format: offer.format, reached: true, elapsed: 0, musicCore: offer)
    }

    // Headers are read from the in-memory Go offer for this exact HTTPS URL.
    static func playbackHeaders(_ url: URL) -> [String: String] {
        guard url.scheme == "https" else { return [:] }
        return (try? JSONDecoder().decode([String: String].self,
                                          from: Data(ProbeStreamHeaders(url.absoluteString).utf8))) ?? [:]
    }
}

private actor MusicCoreRequests {
    static let shared = MusicCoreRequests()
    private struct Key: Hashable {
        let pin: CustomSourcePin
        let query: AudioSourceQuery
        let epoch: UInt64
    }
    private var active: [Key: Task<CustomSourceResults.Found, Error>] = [:]

    func run(pin: CustomSourcePin, query: AudioSourceQuery, epoch: UInt64,
             resolve: @escaping @Sendable () async throws -> CustomSourceResults.Found) async throws -> CustomSourceResults.Found {
        let key = Key(pin: pin, query: query, epoch: epoch)
        if let existing = active[key] { return try await existing.value }
        let task = Task { try await resolve() }
        active[key] = task
        defer { active[key] = nil }
        return try await task.value
    }
}

private actor MusicCoreSongMatches {
    static let shared = MusicCoreSongMatches()
    private struct Key: Hashable {
        let site: MusicCoreSite
        let query: AudioSourceQuery
        let version: UInt64
        let alternate: Bool
    }
    private struct Hit: Decodable, Sendable {
        let ID, Title, Artist, Album: String
        let Seconds: Int64
    }
    private struct Result: Decodable, Sendable {
        let Status: String
        let Songs: [Hit]?
    }
    private var pending: [Key: (expires: Date, task: Task<String?, Error>)] = [:]

    func match(_ site: MusicCoreSite, query: AudioSourceQuery, version: UInt64, download: Bool) async throws -> String {
        if let exact = site.originalID(query), !exact.isEmpty { return exact }
        if let hit = try await lookup(site, query: query, version: version, alternate: false, keyword: query.keyword) { return hit }
        if download, let title = MusicCoreRanking.alternateKeyword(title: query.title, original: query.keyword),
           let hit = try await lookup(site, query: query, version: version, alternate: true, keyword: title) { return hit }
        throw AudioSourceMiss.noMatch
    }

    private func lookup(_ site: MusicCoreSite, query: AudioSourceQuery, version: UInt64,
                        alternate: Bool, keyword: String) async throws -> String? {
        let key = Key(site: site, query: query, version: version, alternate: alternate)
        let now = Date()
        let task: Task<String?, Error>
        if let hit = pending[key], hit.expires > now {
            task = hit.task
        } else {
            pending = pending.filter { $0.value.expires > now }
            if pending.count >= 256, let oldest = pending.min(by: { $0.value.expires < $1.value.expires }) {
                pending[oldest.key] = nil
            }
            task = Task {
                let value: Result = try await MusicCoreSource.read { ProbeSearch(site.rawValue, keyword) }
                guard value.Status == "ok" else { throw MusicCoreError(status: value.Status) }
                let options = (value.Songs ?? []).compactMap { hit -> AudioSourceCandidate<String>? in
                    guard !hit.ID.isEmpty, hit.Seconds > 0, hit.Seconds <= 86_400 else { return nil }
                    return AudioSourceCandidate(title: hit.Title, artist: hit.Artist, album: hit.Album,
                                                durationMS: Int(hit.Seconds) * 1000, payload: hit.ID)
                }
                return AudioSourceTrackMatcher.best(query, in: options)
            }
            pending[key] = (now.addingTimeInterval(300), task)
        }
        let matched: String?
        do { matched = try await task.value }
        catch {
            pending[key] = nil
            throw error
        }
        try Task.checkCancellation()
        return matched
    }
}
#endif
