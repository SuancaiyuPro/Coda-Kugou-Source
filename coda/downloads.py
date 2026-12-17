# Used by apply.py on the pinned upstream sources.
picker='Features/Shared/DownloadSourcePicker.swift'
edit(picker, '                Section {\n                    Button { download(quality: settings.preferredDownloadQuality) } label: {','''                #if os(iOS)
                MCDownloadSection(track: track) { pin, quality in
                    download(pin: pin, quality: quality)
                }
                #endif
                Section {
                    Button { download(quality: settings.preferredDownloadQuality) } label: {''')
edit(picker, '按音源列表顺序查找，与直接下载相同。','内置歌曲优先使用原平台，再尝试酷我和其他启用的平台。自动选择可能获得较低音质。')
alert='Features/Shared/MeteredDownloadAlert.swift'
edit(alert,'        guard CustomSourceStore.shared.hasEnabledSources else {','''        #if os(iOS)
        let builtIn = !MCSite.enabled.isEmpty
        #else
        let builtIn = false
        #endif
        guard builtIn || CustomSourceStore.shared.hasEnabledSources else {''',2)
source = 'Core/Storage/CustomSourceDownload.swift'
edit(source,'        let custom = CustomAudioSource()','''        #if os(iOS)
        let native = await MCSite.enabled
        if !native.isEmpty {
            let customEnabled = await CustomAudioSource().isAvailable()
            if MCSite.site(track.provider) != nil || !customEnabled {
                do { return try await MCDownload.automatic(track, level: level, scope: accountScope) }
                catch is CancellationError { throw CancellationError() }
                catch { if !customEnabled { throw error } }
            }
        }
        #endif
        let custom = CustomAudioSource()''')
edit(source,'        guard await CustomSourceStore.shared.sources.contains(where:', '''        #if os(iOS)
        if pin.sourceID == MCDownload.sourceID {
            return try await MCDownload.pinned(track, pin, accountScope)
        }
        #endif
        guard await CustomSourceStore.shared.sources.contains(where:''')
edit('Core/Storage/OfflineAudio.swift','struct OfflineAudioResource {\n    let descriptor: OfflineAudioDescriptor\n    let url: URL','''struct OfflineAudioResource {
    let descriptor: OfflineAudioDescriptor
    let url: URL
    #if os(iOS)
    var mcTicket: String? = nil
    #endif''')
dm = 'Core/Storage/DownloadManager.swift'
edit(dm, '        return await CustomAudioSource().isAvailable()', '''        #if os(iOS)
        if !MCSite.enabled.isEmpty { return true }
        #endif
        return await CustomAudioSource().isAvailable()''')
edit(dm,'        if let offline = error as? OfflineAudioError {','''        #if os(iOS)
        if let native = error as? MCError { return native.localizedDescription }
        #endif
        if let offline = error as? OfflineAudioError {''')
edit(dm,'            transport.start(resource: resource, token: token,','''            #if os(iOS)
            if let ticket = resource.mcTicket {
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
edit(dm,'    private func handle(_ event: DownloadTransportEvent) async {','''    #if os(iOS)
    private func receiveMusicCore(_ job: DownloadJob, token: String, ticket: String,
                                  descriptor: OfflineAudioDescriptor) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mc-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try await MCDownload.transfer(ticket: ticket, to: folder, format: descriptor.identity.format) { bytes, total in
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
        try await store.importDownload(at: file, descriptor: descriptor, name: Self.fileName(for: job.track))
        if current(job) {
            await complete(job: job, descriptor: descriptor)
            fetchMetadata(job)
        } else { try? await store.remove(id: descriptor.identity.id) }
    }
    #endif

    private func handle(_ event: DownloadTransportEvent) async {''')
