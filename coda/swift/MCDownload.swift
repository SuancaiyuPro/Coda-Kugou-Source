// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import SwiftUI
import MusicCore

enum MCDownload {
    static let sourceID = "local.musiccore.v1"
    struct Choice: Codable {
        let recording: MCRecording
        let requested: String
        let quality: String
        let format: String
        let trackID: Int

        // The persisted queue contains only a song ID and tier, never a URL,
        // account, QR challenge, or reusable ticket.
        func pin() throws -> CustomSourcePin {
            CustomSourcePin(sourceID: MCDownload.sourceID, sourceName: recording.site.name + " · MC",
                            platform: recording.site.rawValue, token: try JSONEncoder().encode(self).base64EncodedString())
        }
    }

    static func pinned(_ track: Track, _ pin: CustomSourcePin, _ scope: String) async throws -> OfflineAudioResource {
        guard let data = Data(base64Encoded: pin.token),
              let choice = try? JSONDecoder().decode(Choice.self, from: data),
              choice.trackID == track.id, choice.recording.site.rawValue == pin.platform,
              await MCSite.enabled.contains(choice.recording.site) else {
            throw MCError("请启用所选平台并重新选择下载音质")
        }
        let offer = try await MCBridge.inspect(choice.recording, choice.requested)
        guard offer.Format == choice.format, offer.quality.rawValue == choice.quality else {
            throw MCError("平台返回的格式或音质已改变，请重新选择")
        }
        return try resource(track, offer, scope)
    }

    static func automatic(_ track: Track, level: String, scope: String) async throws -> OfflineAudioResource {
        let active = await MCSite.enabled
        let query = AudioSourceQuery(track: track)
        var sites = [MCSite]()
        for site in [MCSite.site(track.provider), MCSite.kuwo].compactMap({ $0 }) + active
            where active.contains(site) && !sites.contains(site) { sites.append(site) }
        let tier = MCBridge.requested(AudioQuality(rawValue: level) ?? .exhigh)
        var failure: Error = AudioSourceMiss.noMatch
        for site in sites {
            try Task.checkCancellation()
            do {
                let recording = try await MCBridge.recording(query, on: site)
                let offer = try await MCBridge.inspect(recording, tier)
                return try resource(track, offer, scope)
            } catch is CancellationError { throw CancellationError() }
            catch { if site == sites.first { failure = error } }
        }
        throw failure
    }

    private static func resource(_ track: Track, _ offer: MCOffer, _ scope: String) throws -> OfflineAudioResource {
        guard let format = OfflineAudioFormat(rawValue: offer.Format), offer.Size > 0 else {
            throw OfflineAudioError.invalidResource
        }
        let id = OfflineAudioIdentity(accountScope: scope, trackID: track.id, source: CustomSourceDownload.source,
                                      quality: offer.quality.rawValue, format: format, contentMD5: "")
        let descriptor = OfflineAudioDescriptor(identity: id, byteCount: offer.Size,
                                               duration: track.duration > 0 ? track.duration : Double(offer.Seconds))
        try descriptor.validate()
        return OfflineAudioResource(descriptor: descriptor, url: try offer.url(), mcTicket: offer.Ticket)
    }

    struct Progress: Decodable { let Status: String; let Bytes, Total: Int64 }

    // Use the tested Go transfer for segment limits, provider request headers,
    // prefix/length/checksum checks. Coda still validates the decoded file.
    @MainActor static func transfer(ticket: String, to directory: URL, format: OfflineAudioFormat,
                                    progress: (Int64, Int64) async throws -> Void) async throws -> URL {
        try Task.checkCancellation()
        let start = ProbeBegin(ticket, directory.path)
        guard start == "running" else { throw MCError(MCError.describe(start)) }
        defer { ProbeCancel(ticket); ProbeForget(ticket) }
        while true {
            try Task.checkCancellation()
            let value = try JSONDecoder().decode(Progress.self, from: Data(ProbeProgress(ticket).utf8))
            try await progress(value.Bytes, value.Total)
            switch value.Status {
            case "ok": return directory.appendingPathComponent(ticket + "." + format.rawValue)
            case "running": try await Task.sleep(nanoseconds: 180_000_000)
            default: throw MCError(MCError.describe(value.Status))
            }
        }
    }
}

struct MCDownloadSection: View {
    let track: Track
    let choose: (CustomSourcePin, AudioQuality) -> Void
    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var accounts = MCAccounts.shared
    @State private var selected: MCSite?
    @State private var busy = false
    @State private var message = ""
    @State private var rows: [Row] = []
    @State private var request = UUID()
    @State private var operation: Task<Void, Never>?

    struct Row: Identifiable {
        let offer: MCOffer
        let pin: CustomSourcePin
        var id: String { offer.fingerprint }
    }
    private var sites: [MCSite] { aggregate.browsingProviders.compactMap { MCSite.site($0) } }
    private var current: MCSite {
        if let selected, sites.contains(selected) { return selected }
        if let own = MCSite.site(track.provider), sites.contains(own) { return own }
        return sites.contains(.kuwo) ? .kuwo : (sites.first ?? .kuwo)
    }

    var body: some View {
        if !sites.isEmpty {
            Section {
                Picker("音乐平台", selection: Binding(get: { current }, set: { selected = $0; reset() })) {
                    ForEach(sites) { site in Text(site.name).tag(site) }
                }
                Button { if busy { reset() } else { inspect(current) } } label: {
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Text(busy ? "停止查询" : (rows.isEmpty ? "查询可下载音质" : "重新查询"))
                    }
                }
                ForEach(rows) { row in
                    Button { choose(row.pin, row.offer.quality) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.offer.title).font(.body.weight(.medium))
                                Text(row.offer.details).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle").font(.title3)
                        }.contentShape(Rectangle())
                    }
                }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("MusicCore · " + accounts.subtitle(current))
            } footer: {
                Text("按实际音频显示，相同文件只列一次。轻点音质即可下载，完成前请保持应用在前台。")
            }
            .onChange(of: current) { _ in reset() }
            .onChange(of: accounts.saved) { _ in reset() }
            .onDisappear { reset() }
        }
    }

    private func reset() {
        operation?.cancel()
        operation = nil
        request = UUID()
        rows = []
        message = ""
        busy = false
    }

    private func inspect(_ site: MCSite) {
        reset()
        let id = request
        busy = true
        message = "正在匹配歌曲…"
        operation = Task { @MainActor in
            defer { if request == id { busy = false } }
            do {
                let item = try await MCBridge.recording(AudioSourceQuery(track: track), on: site)
                let tiers = MCBridge.tiers(site)
                var failure = ""
                for (i, tier) in tiers.enumerated() {
                    guard !Task.isCancelled && id == request else { return }
                    message = "正在检查 \(i+1)/\(tiers.count)…"
                    do {
                        let value = try await MCBridge.inspect(item, tier)
                        guard id == request && !Task.isCancelled else { return }
                        guard value.Size > 0 else { failure = "平台没有返回可校验的文件长度"; continue }
                        guard !rows.contains(where: { $0.id == value.fingerprint }) else { continue }
                        let choice = MCDownload.Choice(recording: item, requested: tier, quality: value.quality.rawValue,
                                                       format: value.Format, trackID: track.id)
                        rows.append(Row(offer: value, pin: try choice.pin()))
                    } catch is CancellationError { return }
                    catch { if failure.isEmpty { failure = error.localizedDescription } }
                }
                if id == request { message = rows.isEmpty ? failure : "" }
            } catch {
                if !Task.isCancelled && id == request { message = error.localizedDescription }
            }
        }
    }
}
#endif
