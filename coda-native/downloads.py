# Called by apply.py with the helpers for the pinned Coda tree.
download = "Core/Storage/CustomSourceDownload.swift"
replace(download, '''        case .found(let winner):
            return try await resource''', '''        case .found(let winner):
            #if os(iOS)
            if let pin = winner.pin, pin.sourceID == MusicCoreSource.id {
                return try await resource(track: track, pin: pin, accountScope: accountScope)
            }
            #endif
            return try await resource''')
replace(download, '''        let query = AudioSourceQuery(track: track)
        let wanted = CustomSourcePin.quality(token: pin.token)''', '''        let query = AudioSourceQuery(track: track)
        #if os(iOS)
        if pin.sourceID == MusicCoreSource.id {
            guard let site = MusicCoreSite(code: pin.platform) else { throw AudioSourceMiss.noMatch }
            _ = try await MusicCoreAccounts.shared.requestVersion(site)
            let found: CustomSourceResults.Found
            if let known = await CustomSourceResults.shared.found(query, pin), known.musicCore != nil { found = known }
            else { found = try await CustomAudioSource.ask(pin, backend: .musicCore, query: query) }
            guard let offer = found.musicCore else { throw OfflineAudioError.invalidResource }
            return try MusicCoreDownload.resource(offer, track: track, url: found.stream.url, scope: accountScope)
        }
        #endif
        let wanted = CustomSourcePin.quality(token: pin.token)''')
replace(download, '''        let (runtime, _) = try await CustomSourceStore.shared.runtime(for: pin.sourceID)
        guard let info = try await CustomAudioSource.musicInfo(platform: pin.platform, query: query) else {
            throw AudioSourceMiss.noMatch
        }
        let url = try await CustomAudioSource.ask(pin, info: info, runtime: runtime, query: query).stream.url''',
        '''        let (backend, _) = try await CustomSourceStore.shared.backend(for: pin.sourceID)
        let url = try await CustomAudioSource.ask(pin, backend: backend, query: query).stream.url''')
replace("Core/Storage/OfflineAudio.swift", '''struct OfflineAudioResource {
    let descriptor: OfflineAudioDescriptor
    let url: URL
}''', '''struct OfflineAudioResource {
    let descriptor: OfflineAudioDescriptor
    let url: URL
    #if os(iOS)
    var musicCoreTicket: String? = nil
    #endif
}''')
manager = "Core/Storage/DownloadManager.swift"
replace(manager, '''            if resumeData == nil {
                catalog.jobs[i].receivedBytes = 0''', '''            #if os(iOS)
            if resource.musicCoreTicket != nil, resumeData != nil {
                resumeData = nil
                try await persistence.saveResumeData(nil, jobID: job.id)
            }
            guard current(job), let i = index(job.id) else { return }
            #endif
            if resumeData == nil {
                catalog.jobs[i].receivedBytes = 0''')
replace(manager, '''            transport.start(resource: resource, token: token,''', '''            #if os(iOS)
            if let ticket = resource.musicCoreTicket {
                do {
                    try await receiveMusicCore(job, token: token, ticket: ticket, descriptor: resource.descriptor)
                } catch {
                    await store.releaseDownloadReservation(token: token)
                    throw error
                }
                await store.releaseDownloadReservation(token: token)
                return
            }
            #endif
            transport.start(resource: resource, token: token,''')
replace(manager, '''    private func handle(_ event: DownloadTransportEvent) async {''', '''    #if os(iOS)
    private func receiveMusicCore(_ job: DownloadJob, token: String, ticket: String,
                                  descriptor: OfflineAudioDescriptor) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = try await MusicCoreDownload.receive(ticket: ticket, directory: dir, format: descriptor.identity.format) { bytes, total in
            guard self.current(job), let i = self.index(job.id) else { throw CancellationError() }
            guard self.network.permits(self.catalog.jobs[i]) else {
                self.catalog.jobs[i].status = .waitingNetwork
                self.catalog.jobs[i].attempt = nil
                self.publish()
                try? await self.persist()
                throw CancellationError()
            }
            await self.handle(.progress(token: token, received: bytes, expected: total))
        }
        guard current(job), let i = index(job.id) else { return }
        catalog.jobs[i].status = .verifying
        publish()
        try await persist()
        guard current(job) else { return }
        try await store.importDownload(at: audio, descriptor: descriptor, name: Self.fileName(for: job.track))
        if current(job) {
            await complete(job: job, descriptor: descriptor)
            fetchMetadata(job)
        } else { try? await store.remove(id: descriptor.identity.id) }
    }
    #endif

    private func handle(_ event: DownloadTransportEvent) async {''')
replace(manager, '''    static func message(for error: Error) -> String {
        if let offline''', '''    static func message(for error: Error) -> String {
        #if os(iOS)
        if let error = error as? MusicCoreError { return error.localizedDescription }
        #endif
        if let offline''')

# Public direct media can be handed to Coda's persistent URLSession.
# Keep credentials, signed URLs and adapter tickets out of the job catalog.
replace("Core/Storage/OfflineAudio.swift", "    var musicCoreTicket: String? = nil", """    var musicCoreTicket: String? = nil
    var musicCoreFile: MusicCoreFile? = nil
    var musicCoreHeaders: [String: String]? = nil""")
replace(download, "url: found.stream.url, scope: accountScope)", "url: found.stream.url, scope: accountScope, pin: pin)")
models = "Core/Storage/DownloadModels.swift"
replace(models, "    var retries = 0", """    var retries = 0
    #if os(iOS)
    var musicCoreFile: MusicCoreFile?
    var musicCoreExcluded: [MusicCoreFile]?
    var musicCoreAutomatic: Bool?
    #endif""")
replace(models, "        descriptor = nil", """        descriptor = nil
        #if os(iOS)
        musicCoreFile = nil
        musicCoreExcluded = nil
        musicCoreAutomatic = nil
        #endif""")
transportFile = "Core/Storage/BackgroundDownloadTransport.swift"
replace(transportFile, "        let preferred = NeteaseCDNHost.preferred(for: resource.url)", """        #if os(iOS)
        let preferred = resource.musicCoreFile == nil ? NeteaseCDNHost.preferred(for: resource.url) : resource.url
        #else
        let preferred = NeteaseCDNHost.preferred(for: resource.url)
        #endif""")
replace(transportFile, "        let task = resumeData.map", """        #if os(iOS)
        if let headers = resource.musicCoreHeaders {
            request.setValue(nil, forHTTPHeaderField: "User-Agent")
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        }
        #endif
        let task = resumeData.map""")
replace(manager, "            if resource.musicCoreTicket != nil, resumeData != nil {", """            if resumeData != nil && (resource.musicCoreTicket != nil || catalog.jobs[i].musicCoreFile != resource.musicCoreFile) {""")
replace(manager, "            catalog.jobs[i].descriptor = resource.descriptor", """            #if os(iOS)
            catalog.jobs[i].musicCoreFile = resource.musicCoreFile
            catalog.jobs[i].musicCoreAutomatic = automatic && resource.musicCoreFile != nil
            #endif
            catalog.jobs[i].descriptor = resource.descriptor""")
replace(manager, "                try await store.importDownload(at: transport.inbox.appendingPathComponent(receipt.fileName)", """                #if os(iOS)
                if let file = job.musicCoreFile {
                    try MusicCoreDownload.verify(transport.inbox.appendingPathComponent(receipt.fileName), match: file)
                }
                #endif
                try await store.importDownload(at: transport.inbox.appendingPathComponent(receipt.fileName)""")
replace(manager, "            if let pin = job.pin, checksCustomSource {", """            #if os(iOS)
            let automatic = checksCustomSource && (job.pin.map { $0.sourceID == MusicCoreSource.id && $0.platform == "best" }
                ?? (job.quality == AudioQuality.hires.rawValue && CustomSourceStore.shared.enabledSources.map { $0.id } == [MusicCoreSource.id]))
            var selected = job.pin
            if automatic {
                selected = try await DownloadSourceSearch.highestNative(job.track, excluding: job.musicCoreExcluded ?? [])
            }
            #else
            let selected = job.pin
            #endif
            if let pin = selected, checksCustomSource {""")
replace(manager, "            resumed.append(job)", """            #if os(iOS)
            if job.status == .failed || job.status == .unavailable { catalog.jobs[i].musicCoreExcluded = nil }
            #endif
            resumed.append(job)""")
replace(manager, "        let delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]", """        #if os(iOS)
        let live = catalog.jobs[i]
        let rejected = (error as? RejectedResponse)?.statusCode ?? 0
        let badAudio = (error as? OfflineAudioError).map {
            [.invalidAudio, .checksumMismatch, .changedResource, .incomplete, .invalidResponse].contains($0)
        } ?? false
        let candidateError = (error as? MusicCoreError)?.transferFailure == true || badAudio ||
            [404, 410, 416, 500, 502, 503, 504].contains(rejected)
        if let file = live.musicCoreFile, [.downloading, .verifying].contains(live.status),
           network.permits(live), MusicCoreFile.canFallback(automatic: live.musicCoreAutomatic == true,
                failures: live.musicCoreExcluded?.count ?? 0, retryable: candidateError) {
            try? await persistence.saveResumeData(nil, jobID: job.id)
            guard current(job), let j = index(job.id) else { return }
            catalog.jobs[j].musicCoreExcluded = (live.musicCoreExcluded ?? []) + [file]
            catalog.jobs[j].musicCoreFile = nil
            catalog.jobs[j].attempt = nil
            catalog.jobs[j].descriptor = nil
            catalog.jobs[j].receivedBytes = 0
            catalog.jobs[j].expectedBytes = 0
            catalog.jobs[j].status = .queued
            catalog.jobs[j].errorMessage = nil
            progress.values[job.id] = nil
            if workers[job.id]?.attempt == job.attempt { workers[job.id] = nil }
            RunLog.info(.download, "MusicCore 自动下载候选失效，重新按实际音质选择")
            publish(); try? await persist(); schedule()
            return
        }
        #endif
        let delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]""")

# Finish only MusicCore files. Existing scripts retain their original import.
replace(models, "    var musicCoreAutomatic: Bool?", """    var musicCoreAutomatic: Bool?
    var musicCoreSpecs: String?
    var musicCoreTagged: Bool?""")
replace(models, "        musicCoreAutomatic = nil", """        musicCoreAutomatic = nil
        musicCoreSpecs = nil
        musicCoreTagged = nil""")
replace(manager, "            if let ticket = resource.musicCoreTicket {", """            if let ticket = resource.musicCoreTicket {
                fetchMetadata(job)""")
replace(manager, """        try await store.importDownload(at: audio, descriptor: descriptor, name: Self.fileName(for: job.track))
        if current(job) {
            await complete(job: job, descriptor: descriptor)
            fetchMetadata(job)
        } else { try? await store.remove(id: descriptor.identity.id) }""", """        let saved = try await importMusicCore(audio, job: job, descriptor: descriptor)
        if current(job) {
            await complete(job: job, descriptor: saved)
            fetchMetadata(job)
        } else { try? await store.remove(id: saved.identity.id) }""")
replace(manager, """                try await store.importDownload(at: transport.inbox.appendingPathComponent(receipt.fileName), descriptor: descriptor,
                                               name: Self.fileName(for: job.track))
                if current(job) { await complete(job: job, descriptor: descriptor) }
                else { try? await store.remove(id: descriptor.identity.id) }""", """                let input = transport.inbox.appendingPathComponent(receipt.fileName)
                var saved = descriptor
                #if os(iOS)
                if job.musicCoreFile != nil {
                    saved = try await importMusicCore(input, job: job, descriptor: descriptor)
                } else {
                    try await store.importDownload(at: input, descriptor: descriptor, name: Self.fileName(for: job.track))
                }
                #else
                try await store.importDownload(at: input, descriptor: descriptor, name: Self.fileName(for: job.track))
                #endif
                if current(job) { await complete(job: job, descriptor: saved) }
                else { try? await store.remove(id: saved.identity.id) }""")
replace(manager, "    private func receiveMusicCore(_ job:", '''    private func importMusicCore(_ input: URL, job: DownloadJob,
                                 descriptor: OfflineAudioDescriptor) async throws -> OfflineAudioDescriptor {
        guard current(job), let i = index(job.id), let file = catalog.jobs[i].musicCoreFile else { throw CancellationError() }
        let track = job.track
        let embed = UserDefaults.standard.object(forKey: "musiccore.embedTags") as? Bool ?? true
        let artist = track.artists.map { $0.name }.filter { !$0.isEmpty }.joined(separator: ", ")
        let platform = MusicCoreSite(code: file.platform)?.name ?? file.platform
        let quality = AudioQuality(rawValue: descriptor.identity.quality)?.displayName ?? descriptor.identity.quality
        let pattern = UserDefaults.standard.string(forKey: MusicCoreNaming.key) ?? MusicCoreNaming.standard
        let name = MusicCoreNaming.name(pattern, title: track.name, artist: artist, album: track.album.name,
                                         platform: platform, quality: quality)
        var cover: Data?
        var lyrics = ""
        if embed {
            // Give concurrent display-data fetches a bounded head start.
            for _ in 0..<20 {
                if displayWorkers[job.id] == nil { break }
                guard current(job) else { throw CancellationError() }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            if let path = track.album.picUrl, let url = URL(string: path) {
                cover = await metadata.artwork(url: url, scope: scope)
            }
            if let text = await metadata.lyrics(trackID: track.id, scope: scope)?.response?.lrc?.lyric,
               text.utf8.count <= 512 * 1024 { lyrics = text }
        }
        guard current(job) else { throw CancellationError() }
        let fields = MusicCoreTags(title: track.name, artist: artist, album: track.album.name, lyrics: lyrics)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = try await MusicCoreFinisher.shared.prepare(input, descriptor: descriptor, folder: dir,
                                                               tags: fields, artwork: cover, embed: embed)
        guard current(job) else { throw CancellationError() }
        var saved = output.descriptor
        var tagged = output.tagged
        do {
            try await store.importDownload(at: output.url, descriptor: saved, name: name)
        } catch {
            guard output.tagged, current(job), !(error is CancellationError) else { throw error }
            // The original is retained until the tagged copy decodes completely.
            try await store.importDownload(at: input, descriptor: descriptor, name: name)
            saved = descriptor
            tagged = false
        }
        if current(job), let j = index(job.id) {
            catalog.jobs[j].musicCoreSpecs = output.specs?.summary
            catalog.jobs[j].musicCoreTagged = tagged
        }
        return saved
    }

    private func receiveMusicCore(_ job:''')
replace("Features/Pages/DownloadedMusicView.swift", "        if let job, job.status == .complete {", """        if let job, job.status == .complete {
            #if os(iOS)
            if let specs = job.musicCoreSpecs {
                Menu("下载文件信息") {
                    Text(specs)
                    Text(job.musicCoreTagged == true ? "已写入标签" : "保留原文件")
                }
            }
            #endif""")
