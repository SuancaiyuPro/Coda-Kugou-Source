# Download-only improvements. Keep the stored pin intact when a service
# responds with a different quality; it still identifies the request to repeat.
view = "Features/Shared/DownloadSourcePicker.swift"
replace(view, '                    Button { download(quality: settings.preferredDownloadQuality) } label: {', '''                    #if os(iOS)
                    if search.sources.contains(where: { $0.id == MusicCoreSource.id }) {
                        Button {
                            let pin = CustomSourcePin(sourceID: MusicCoreSource.id, sourceName: MusicCoreSource.name,
                                                      platform: "best", token: "hires")
                            download(pin: pin, quality: .hires)
                        } label: {
                            LabeledContent("自动选择最高音质", value: "MusicCore")
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    #endif
                    Button { download(quality: settings.preferredDownloadQuality) } label: {''')
replace(view, '                    Text("按音源列表顺序查找，与直接下载相同。")', '''                    #if os(iOS)
                    if search.sources.contains(where: { $0.id == MusicCoreSource.id }) {
                        Text("最高音质会比较 MusicCore 已启用平台的实际音质。指定音质时按所选档位查找。")
                    } else {
                        Text("按音源列表顺序查找，与直接下载相同。")
                    }
                    #else
                    Text("按音源列表顺序查找，与直接下载相同。")
                    #endif''')
replace(view, '        let isCurrent = row.pin == currentPin', '''        #if os(iOS)
        let actual = search.nativeOffer(row.pin)
        #else
        let actual: AudioQuality? = nil
        #endif
        var tierTitle = CustomSourcePin.tokenTitle(row.pin.token)
        var shownDetail: String?
        #if os(iOS)
        if let actual, let found {
            tierTitle = actual.quality.displayName
            var items = [actual.Format.uppercased()]
            if actual.Bits > 0 { items.append(String(actual.Bits) + " bit") }
            if actual.Rate > 0 { items.append(String(format: "%g kHz", Double(actual.Rate) / 1000)) }
            if actual.Kbps > 0 { items.append("约 " + String(actual.Kbps) + " kbps") }
            items.append(ByteCountFormatter.string(fromByteCount: actual.Size, countStyle: .file))
            if found.elapsed > 0 { items.append(String(format: "%.1f 秒", found.elapsed)) }
            shownDetail = items.joined(separator: " · ")
        }
        #endif
        let isCurrent = row.pin == currentPin''')
replace(view, ' · \\(CustomSourcePin.tokenTitle(row.pin.token))",',' · \\(tierTitle)",')
replace(view, 'detail: detail, warning: Self.warning(row.result, requested: requested),',
        'detail: shownDetail ?? detail, warning: shownDetail == nil ? Self.warning(row.result, requested: requested) : nil,')

replace(picker, "    /// The best result found and what it serves.",'''    #if os(iOS)
    func nativeOffer(_ pin: CustomSourcePin) -> MusicCoreOffer? {
        guard allowsDownloadOnly, pin.sourceID == MusicCoreSource.id else { return nil }
        return CustomSourceResults.shared.found(query, pin)?.musicCore
    }

    static func highestNative(_ track: Track) async throws -> CustomSourcePin {
        let search = DownloadSourceSearch(track: track)
        await search.askRemaining(sourceID: MusicCoreSource.id)
        try Task.checkCancellation()
        search.refresh()
        let rows = search.sources.first { $0.id == MusicCoreSource.id }?.platforms.flatMap { $0.rows } ?? []
        var winner: (CustomSourcePin, [Int])?
        var failure: String?
        for row in rows {
            if case .failed(let message)? = row.result, failure == nil { failure = message }
            guard case .found? = row.result, let offer = search.nativeOffer(row.pin),
                  offer.Size > 0, offer.format != nil else { continue }
            if winner.map({ MusicCoreRanking.precedes($0.1, offer.score) }) ?? true {
                winner = (row.pin, offer.score)
            }
        }
        guard let winner else { throw MusicCoreError(failure ?? "MusicCore 没有可用的下载音源") }
        return winner.0
    }
    #endif

    /// The best result found and what it serves.''')
replace(picker, "            if l != r { return l < r }", """            if l != r { return l < r }
            #if os(iOS)
            if let a = nativeOffer(lhs.0), let b = nativeOffer(rhs.0) {
                return MusicCoreRanking.precedes(a.score, b.score)
            }
            #endif""")
replace(picker, '                source.platforms = codes.map { code in', '''                #if os(iOS)
                var downloadFiles = Set<String>()
                #endif
                source.platforms = codes.map { code in''')
replace(picker, '                            if case .found(let file) = outcome, let fingerprint = file.musicCore?.fingerprint,',
'''                            if allowsDownloadOnly, case .found(let file) = outcome, let offer = file.musicCore {
                                guard offer.Size > 0, offer.format != nil else {
                                    row.result = .failed("无法确认下载文件格式或大小")
                                    return row
                                }
                                if let key = MusicCoreRanking.fingerprint(prefix: offer.Prefix, size: offer.Size,
                                                                          format: offer.Format, platform: code),
                                   !downloadFiles.insert(key).inserted { return nil }
                            }
                            if case .found(let file) = outcome, let fingerprint = file.musicCore?.fingerprint,''')
replace(picker, '            switch row.result {\n            case .found?: if firstFoundOnly', '''            #if os(iOS)
            if allowsDownloadOnly && sourceID == MusicCoreSource.id && firstFoundOnly {
                let best = rows().compactMap { nativeOffer($0.pin)?.quality }.map(Self.rank).max()
                let next = Self.rank(CustomSourcePin.quality(token: pin.token))
                if !MusicCoreRanking.needsProbe(best: best, next: next) { return }
                if row.result != nil { continue }
                if case .notFound = await ask(pin) { return }
                continue
            }
            #endif
            switch row.result {
            case .found?: if firstFoundOnly''')
replace(download, '            guard let site = MusicCoreSite(code: pin.platform) else { throw AudioSourceMiss.noMatch }', '''            let pin = try await nativeSelection(track: track, requested: pin)
            guard let site = MusicCoreSite(code: pin.platform) else { throw AudioSourceMiss.noMatch }''')
replace(download, '    static let source = "custom"', '''    static let source = "custom"
    #if os(iOS)
    private static func nativeSelection(track: Track, requested: CustomSourcePin) async throws -> CustomSourcePin {
        if requested.platform == "best" { return try await DownloadSourceSearch.highestNative(track) }
        return requested
    }
    #endif''')
replace(download, '        let outcome = await AudioSourceResolver.attempt(custom,', '''        #if os(iOS)
        if quality == .hires, await CustomSourceStore.shared.enabledSources.map({ $0.id }) == [MusicCoreSource.id] {
            let best = try await DownloadSourceSearch.highestNative(track)
            return try await resource(track: track, pin: best, accountScope: accountScope)
        }
        #endif
        let outcome = await AudioSourceResolver.attempt(custom,''')
