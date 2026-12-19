#!/usr/bin/env python3
"""Apply the custom-source integration to the pinned Coda snapshot."""
from pathlib import Path
import shutil
import sys

overlay = Path(__file__).resolve().parent
checkout = Path(sys.argv[1]).resolve()
root = checkout / "Sources/Coda"

def replace(path, before, after):
    file = root / path
    text = file.read_text()
    if text.count(before) != 1:
        raise ValueError(f"{file}: expected one occurrence of {before[:90]!r}")
    file.write_text(text.replace(before, after))

dest = root / "Core/Player/AudioSources/CustomSource"
for file in (overlay / "swift").glob("*.swift"):
    shutil.copyfile(file, dest / file.name)

replace(checkout / "Package.swift",
        '    targets: [\n        .target(\n            name: "CodaCore",\n            dependencies: [',
        '''    targets: [
        .binaryTarget(name: "MusicCore", path: "MusicCore.xcframework"),
        .target(
            name: "CodaCore",
            dependencies: [
                .target(name: "MusicCore", condition: .when(platforms: [.iOS])),''')

base = "Core/Player/AudioSources/CustomSource/"
store = base + "CustomSourceStore.swift"
replace(store, "    var info: [String: String] {", '''    var isMusicCore: Bool {
        #if os(iOS)
        return id == MusicCoreSource.id
        #else
        return false
        #endif
    }

    var info: [String: String] {''')
replace(store, "/// The user's imported audio sources:", '''enum CustomSourceBackend: Sendable {
    case script(LXScriptRuntime)
    #if os(iOS)
    case musicCore
    #endif
}

/// The user's imported audio sources:''')
replace(store, "    static let shared = CustomSourceStore()", '''    #if os(iOS)
    static let shared = CustomSourceStore(includeMusicCore: true)
    #else
    static let shared = CustomSourceStore()
    #endif''')
replace(store, '''    init(fileURL: URL = CodaDirectories.applicationSupport("CustomSources").appendingPathComponent("sources.json")) {''',
        '''    init(fileURL: URL = CodaDirectories.applicationSupport("CustomSources").appendingPathComponent("sources.json"),
         includeMusicCore: Bool = false) {''')
replace(store, "            sources = Self.enabledFirst(stored)\n        }\n    }", '''            sources = Self.enabledFirst(stored.filter { !$0.isMusicCore })
        }
        #if os(iOS)
        if includeMusicCore {
            let defaults = UserDefaults.standard
            let previous = sources.filter(MusicCoreSource.replaces)
            let enabled = defaults.object(forKey: MusicCoreSource.enablePreference) as? Bool
            if enabled == nil, !previous.isEmpty {
                for i in sources.indices where MusicCoreSource.replaces(sources[i]) {
                    sources[i].isEnabled = false
                }
                defaults.set(previous.contains(where: \\.isEnabled), forKey: MusicCoreSource.enablePreference)
                save()
            }
            let builtin = CustomSource(id: MusicCoreSource.id, name: MusicCoreSource.name,
                                       summary: "本机音源", version: "0.2.0", author: "", homepage: "",
                                       script: "", sourceURL: nil,
                                       isEnabled: enabled ?? (previous.isEmpty || previous.contains(where: \\.isEnabled)),
                                       importedAt: .distantPast, capabilities: MusicCoreSource.capabilities())
            sources = Self.enabledFirst([builtin] + sources)
            statuses[builtin.id] = .ready
        }
        #endif
    }''')
replace(store, '''    var enabledSources: [CustomSource] { sources.filter(\\.isEnabled) }
    var hasEnabledSources: Bool { sources.contains(where: \\.isEnabled) }''', '''    var enabledSources: [CustomSource] {
        sources.filter { $0.isEnabled && (!$0.isMusicCore || $0.capabilities?.isEmpty == false) }
    }

    var hasEnabledSources: Bool { !enabledSources.isEmpty }''')
replace(store, '''        let existing = sources.firstIndex { $0.name == String(name.prefix(48)) }''',
        '''        let existing = sources.firstIndex { !$0.isMusicCore && $0.name == String(name.prefix(48)) }''')
replace(store, '''        sources[index].isEnabled = enabled
        sources = Self.enabledFirst(sources)''', '''        sources[index].isEnabled = enabled
        sources = Self.enabledFirst(sources)
        #if os(iOS)
        if id == MusicCoreSource.id {
            UserDefaults.standard.set(enabled, forKey: MusicCoreSource.enablePreference)
            MusicCoreAccounts.shared.sourceChanged()
            return
        }
        #endif''')
replace(store, '''    func remove(_ id: String) {
        if let source''', '''    func remove(_ id: String) {
        guard sources.first(where: { $0.id == id })?.isMusicCore != true else { return }
        if let source''')
replace(store, '''    func reload(_ id: String) async {
        if let source''', '''    func reload(_ id: String) async {
        guard sources.first(where: { $0.id == id })?.isMusicCore != true else { return }
        if let source''')
replace(store, "            for source in enabledSources where runtimes[source.id] == nil && loading[source.id] == nil {",
        "            for source in enabledSources where !source.isMusicCore && runtimes[source.id] == nil && loading[source.id] == nil {")
replace(store, "        guard sources.contains(where: { $0.id == id && $0.isEnabled }) else { return nil }",
        "        guard sources.contains(where: { $0.id == id && $0.isEnabled && !$0.isMusicCore }) else { return nil }")
replace(store, "    // MARK: - Runtimes", '''    #if os(iOS)
    func refreshMusicCoreCapabilities() {
        guard let index = sources.firstIndex(where: \\.isMusicCore) else { return }
        sources[index].capabilities = MusicCoreSource.capabilities()
    }
    #endif

    func backend(for id: String) async throws -> (CustomSourceBackend, LXScriptRuntime.Capabilities) {
        #if os(iOS)
        if id == MusicCoreSource.id {
            guard let source = enabledSources.first(where: \\.isMusicCore),
                  let capabilities = source.capabilities else { throw MusicCoreError("请启用 MusicCore 和所选平台") }
            return (.musicCore, capabilities)
        }
        #endif
        let (runtime, capabilities) = try await runtime(for: id)
        return (.script(runtime), capabilities)
    }

    // MARK: - Runtimes''')
replace(store, "            let data = try JSONEncoder().encode(sources)",
        "            let data = try JSONEncoder().encode(sources.filter { !$0.isMusicCore })")

# The standard source list, playback and download picker use one shared dispatch.
audio = base + "CustomAudioSource.swift"
replace(audio, "        var runtime: LXScriptRuntime?", "        var backend: CustomSourceBackend?")
replace(audio, "        let loaded: [String: Result<(LXScriptRuntime, LXScriptRuntime.Capabilities), Error>]", 
        "        let loaded: [String: Result<(CustomSourceBackend, LXScriptRuntime.Capabilities), Error>]")
replace(audio, "of: (String, Result<(LXScriptRuntime, LXScriptRuntime.Capabilities), Error>).self)",
        "of: (String, Result<(CustomSourceBackend, LXScriptRuntime.Capabilities), Error>).self)")
replace(audio, "try await store.runtime(for: id)", "try await store.backend(for: id)")
replace(audio, "var loaded: [String: Result<(LXScriptRuntime, LXScriptRuntime.Capabilities), Error>]",
        "var loaded: [String: Result<(CustomSourceBackend, LXScriptRuntime.Capabilities), Error>]")
replace(audio, ".success(let (runtime, capabilities))?", ".success(let (backend, capabilities))?")
replace(audio, "                state.runtime = runtime", "                state.backend = backend")
replace(audio, '''                if state.info == nil {
                    guard let info = try await musicInfo(platform: platform, query: query) else {
                        throw AudioSourceMiss.noMatch
                    }
                    state.info = info
                }
                guard let runtime = state.runtime, let info = state.info else { break }
                let result = try await ask(pin, info: info, runtime: runtime, query: query).stream''', '''                guard let backend = state.backend else { break }
                if case .script = backend, state.info == nil {
                    guard let info = try await musicInfo(platform: platform, query: query) else {
                        throw AudioSourceMiss.noMatch
                    }
                    state.info = info
                }
                let result = try await ask(pin, backend: backend, query: query, scriptInfo: state.info).stream''')
replace(audio, '''    static func ask(_ pin: CustomSourcePin, info: [String: Any], runtime: LXScriptRuntime,
                    query: AudioSourceQuery) async throws -> CustomSourceResults.Found {''', '''    static func ask(_ pin: CustomSourcePin, backend: CustomSourceBackend, query: AudioSourceQuery,
                    scriptInfo: [String: Any]? = nil) async throws -> CustomSourceResults.Found {''')
replace(audio, '''                let address = try await runtime.musicURL(platform: pin.platform, quality: pin.token, musicInfo: info)
                var found = try await checked(address, durationMS: durationMS, token: pin.token)''', '''                var found: CustomSourceResults.Found
                switch backend {
                case .script(let runtime):
                    let info: [String: Any]
                    if let scriptInfo { info = scriptInfo }
                    else if let value = try await musicInfo(platform: pin.platform, query: query) { info = value }
                    else { throw AudioSourceMiss.noMatch }
                    let address = try await runtime.musicURL(platform: pin.platform, quality: pin.token, musicInfo: info)
                    found = try await checked(address, durationMS: durationMS, token: pin.token)
                #if os(iOS)
                case .musicCore:
                    found = try await MusicCoreSource.ask(pin, query: query)
                #endif
                }''')
replace(audio, '''                    CustomSourceStats.shared.note(pin.sourceID, platform: pin.platform, token: pin.token, found: false)''',
        '''                    if case .script = backend {
                        CustomSourceStats.shared.note(pin.sourceID, platform: pin.platform, token: pin.token, found: false)
                    }''')
replace(audio, '''        let order = (own.map { [$0] } ?? []) + searchablePlatforms.filter { $0 != own }
        return order.filter { declared[$0] != nil }''', '''        var order = (own.map { [$0] } ?? []) + searchablePlatforms.filter { $0 != own }
        #if os(iOS)
        if origin.rawValue == "bilibili" { order.insert("bi", at: 0) }
        else { order.append("bi") }
        #endif
        return order.filter { declared[$0] != nil }''')

results = base + "CustomSourceResults.swift"
replace(results, "        var elapsed: TimeInterval\n    }", '''        var elapsed: TimeInterval
        #if os(iOS)
        var musicCore: MusicCoreOffer? = nil
        #endif
    }''')
replace(results, "        record.lastAccess = now", '''        #if os(iOS)
        if case .found(let found) = record.outcome,
           let offer = found.musicCore, !MusicCoreSource.isFresh(offer) {
            records[key] = nil
            return nil
        }
        #endif
        record.lastAccess = now''')
replace(results, "    private func trim(now: Date) {", '''    #if os(iOS)
    func clear(sourceID: String, platform: String) {
        records = records.filter { $0.key.sourceID != sourceID || $0.key.platform != platform }
        unplayable = unplayable.filter { $0.key.sourceID != sourceID || $0.key.platform != platform }
        chosen = chosen.filter { $0.value.pin.sourceID != sourceID || $0.value.pin.platform != platform }
        revision &+= 1
    }
    #endif

    private func trim(now: Date) {''')

picker = "Core/Storage/DownloadSourceSearch.swift"
replace(picker, '''        case "mg": return String(localized: "咪咕音乐")''',
        '''        case "mg": return String(localized: "咪咕音乐")
        case "bi": return String(localized: "哔哩哔哩")''')
replace(picker, '''                    Platform(code: code, rows: Self.tokens(declared: capabilities[code] ?? []).map { token in''',
        '''                    #if os(iOS)
                    var nativeFiles = Set<String>()
                    #endif
                    return Platform(code: code, rows: Self.tokens(declared: capabilities[code] ?? []).compactMap { token in''')
replace(picker, '''                        } else if let outcome = results.outcome(query, pin) {
                            row.result''', '''                        } else if let outcome = results.outcome(query, pin) {
                            #if os(iOS)
                            if case .found(let file) = outcome, let fingerprint = file.musicCore?.fingerprint,
                               !nativeFiles.insert(fingerprint).inserted { return nil }
                            #endif
                            row.result''')
replace(picker, "                _ = try await store.runtime(for: sourceID)", "                _ = try await store.backend(for: sourceID)")
replace(picker, '''            let (runtime, _) = try await store.runtime(for: pin.sourceID)
            guard let info = try await CustomAudioSource.musicInfo(platform: pin.platform, query: query) else {
                CustomSourceResults.shared.record(query, pin, .failed(String(localized: "未在该平台找到这首歌")))
                return .notFound
            }
            let found = try await CustomAudioSource.ask(pin, info: info, runtime: runtime, query: query)
            return found.reached ? .found : .failed''', '''            let (backend, _) = try await store.backend(for: pin.sourceID)
            let found = try await CustomAudioSource.ask(pin, backend: backend, query: query)
            return found.reached ? .found : .failed
        } catch AudioSourceMiss.noMatch {
            CustomSourceResults.shared.record(query, pin, .failed(String(localized: "未在该平台找到这首歌")))
            return .notFound''')
replace(picker, '''        let query = AudioSourceQuery(track: track)
        var stream: AudioSourceStream''', '''        #if os(iOS)
        if pin.sourceID == MusicCoreSource.id, let site = MusicCoreSite(code: pin.platform) {
            _ = try await MusicCoreAccounts.shared.requestVersion(site)
        }
        #endif
        let query = AudioSourceQuery(track: track)
        var stream: AudioSourceStream''')
replace(picker, '''            let (runtime, _) = try await CustomSourceStore.shared.runtime(for: pin.sourceID)
            guard let info = try await musicInfo(platform: pin.platform, query: query) else { throw AudioSourceMiss.noMatch }
            stream = try await ask(pin, info: info, runtime: runtime, query: query).stream''',
        '''            let (backend, _) = try await CustomSourceStore.shared.backend(for: pin.sourceID)
            stream = try await ask(pin, backend: backend, query: query).stream''')

# Keep Coda's standard custom-source screen. Only the MusicCore row opens its own settings.
screen = "Features/Pages/CustomSourcesSection.swift"
replace(screen, "    @Published var pendingDeletion: CustomSource?", '''    @Published var pendingDeletion: CustomSource?
    #if os(iOS)
    @Published var showsMusicCore = false
    #endif''')
replace(screen, '''            ForEach(store.sources) { source in
                row(source)
            }''', '''            ForEach(store.sources) { source in
                #if os(iOS)
                if source.isMusicCore {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(get: { source.isEnabled }, set: { store.setEnabled(source.id, $0) })) {
                            Label("MusicCore", systemImage: "waveform")
                        }
                        Button { presentation.showsMusicCore = true } label: {
                            actionLabel("平台开关和扫码登录", systemImage: "person.badge.key")
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                    }
                    .deleteDisabled(true)
                } else {
                    row(source)
                }
                #else
                row(source)
                #endif
            }''')
replace(screen, "            if store.hasEnabledSources {", "            if store.enabledSources.contains(where: { !$0.isMusicCore }) {")
replace(screen, '''struct CustomSourcesPresenter: ViewModifier {
    @ObservedObject var presentation: CustomSourcesPresentation''', '''struct CustomSourcesPresenter: ViewModifier {
    @ObservedObject var presentation: CustomSourcesPresentation
    #if os(iOS)
    @StateObject private var musicCoreSession = MusicCoreSettingsSession()
    #endif''')
replace(screen, '''        content
            .alert("在线导入"''', '''        content
            #if os(iOS)
            .sheet(isPresented: $presentation.showsMusicCore, onDismiss: { musicCoreSession.stop() }) {
                MusicCoreSettings(session: musicCoreSession)
            }
            #endif
            .alert("在线导入"''')

# The player's networking still opens URLs itself. Supply public headers only
# for a validated MusicCore address returned by the source.
remote = "Core/Player/Streaming/Playback/Audio Source/RemoteAudioSource.swift"
replace(remote, '''            self.url = url
            additionalRequestHeaders = httpHeaders''',
        '''            self.url = url
            #if os(iOS)
            let native = MusicCoreSource.playbackHeaders(url)
            additionalRequestHeaders = httpHeaders.merging(native) { _, validated in validated }
            #else
            additionalRequestHeaders = httpHeaders
            #endif''')

exec(compile((overlay / "downloads.py").read_text(), "downloads.py", "exec"))
print("Applied MusicCore inside the existing Coda custom source flow.")

# A Kuwo FLAC offer carries a download ticket rather than a playable address.
# Keep it out of every playback path, including an older saved source pin.
replace(audio, "    let id = AudioSourceID.custom", """    let id = AudioSourceID.custom
    var allowsDownloadOnly = false""")
replace(audio, "await Self.answer(state, round: round, query: query)", 
        "await Self.answer(state, round: round, query: query, allowsDownloadOnly: allowsDownloadOnly)")
replace(audio, "query: AudioSourceQuery) async -> QualityRace.Answer<AudioSourceStream> {",
        "query: AudioSourceQuery, allowsDownloadOnly: Bool) async -> QualityRace.Answer<AudioSourceStream> {")
replace(audio, "            case .found(let result)?:\n                if result.stream.quality",
        """            case .found(let result)?:
                if !allowsDownloadOnly && result.stream.url.scheme == "musiccore-download" { continue }
                if result.stream.quality""")
replace(audio, "                // The server did not answer the check: a lower tier may.",
        """                if !allowsDownloadOnly && result.url.scheme == "musiccore-download" { continue }
                // The server did not answer the check: a lower tier may.""")
replace("Core/Storage/CustomSourceDownload.swift", "        let custom = CustomAudioSource()",
        "        let custom = CustomAudioSource(allowsDownloadOnly: true)")
replace(picker, "    private let firstFoundOnly: Bool", """    private let firstFoundOnly: Bool
    private let allowsDownloadOnly: Bool""")
replace(picker, "firstFoundOnly: Bool = true) {",
        "firstFoundOnly: Bool = true, allowsDownloadOnly: Bool = true) {")
replace(picker, "        self.firstFoundOnly = firstFoundOnly",
        """        self.firstFoundOnly = firstFoundOnly
        self.allowsDownloadOnly = allowsDownloadOnly""")
replace(picker, "                            row.result = DownloadCandidateResult(outcome, token: token)",
        """                            if !allowsDownloadOnly, case .found(let file) = outcome,
                               file.stream.url.scheme == "musiccore-download" {
                                row.result = .failed(String(localized: "仅可下载，下载后可离线播放"))
                            } else {
                                row.result = DownloadCandidateResult(outcome, token: token)
                            }""")
replace(picker, "            return found.reached ? .found : .failed",
        """            if !allowsDownloadOnly && found.stream.url.scheme == "musiccore-download" { return .failed }
            return found.reached ? .found : .failed""")
replace(picker, "        stream.pin = pin\n        await CustomSourceResults.shared.choose(query, pin)",
        """        guard stream.url.scheme != "musiccore-download" else {
            throw AudioSourceMiss.noStream(String(localized: "仅可下载，下载后可离线播放"))
        }
        stream.pin = pin
        await CustomSourceResults.shared.choose(query, pin)""")
replace("Features/Player/PlaybackSourcePicker.swift", "DownloadSourceSearch(track: track)",
        "DownloadSourceSearch(track: track, allowsDownloadOnly: false)")

# Use Coda's existing sign-in controls, with a separate destination only
# for the session created from MusicCore settings.
# Seed the familiar catalog on first visit, through Coda's normal HTTPS
# importer. A removed catalog stays removed until explicitly restored.
indexesFile = "Features/Pages/Plugins/PluginsView.swift"
replace(indexesFile, "struct PluginIndexesView: View {", """struct PluginIndexesView: View {
    private static let musicCoreURLs = [
        "https://cdn.jsdelivr.net/gh/meizijiu-18/coda-plugins@main/index.json",
        "https://raw.githubusercontent.com/meizijiu-18/coda-plugins/main/index.json"
    ]
    @AppStorage("musiccore.meiziIndexOffered.v1") private var indexOffered = false
    @State private var loadingDefault = false
    @State private var defaultFailed = false

    private var hasDefault: Bool {
        manager.indexes.contains { Self.musicCoreURLs.contains($0.url) }
    }

    @MainActor
    private func loadDefault() async {
        guard !loadingDefault else { return }
        loadingDefault = true
        defaultFailed = false
        defer { loadingDefault = false }
        await manager.bootstrap()
        for address in Self.musicCoreURLs {
            guard !Task.isCancelled else { return }
            if hasDefault { indexOffered = true; return }
            do {
                try await manager.addIndex(address)
                indexOffered = true
                return
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
        if !Task.isCancelled { defaultFailed = true }
    }
""")
replace(indexesFile, "                if manager.indexes.isEmpty {", """                if loadingDefault {
                    Section { ProgressView("正在加载内置插件源…") }
                } else if !hasDefault && (indexOffered || defaultFailed) {
                    Section {
                        Button(defaultFailed ? "重试加载内置插件源" : "恢复内置插件源") {
                            Task { await loadDefault() }
                        }
                    } footer: {
                        Text("meizi 的 Coda 插件源 · meizijiu-18/coda-plugins")
                    }
                }
                if manager.indexes.isEmpty && !loadingDefault && !defaultFailed && !indexOffered {""")
replace(indexesFile, '        .navigationTitle("插件源")', '''        .navigationTitle("插件源")
        .task {
            if !indexOffered { await loadDefault() }
        }''')
replace(indexesFile, '        .refreshable { await manager.refreshIndexes() }', '''        .refreshable {
            await manager.refreshIndexes()
            if !indexOffered && !hasDefault { await loadDefault() }
        }''')
replace(indexesFile, '                            Text(index.name)', '''                            Text(index.name)
                            if Self.musicCoreURLs.contains(index.url) {
                                Text("内置").font(.caption).foregroundStyle(.secondary)
                            }''')
replace(indexesFile, '                            Button("移除") { manager.removeIndex(index.url) }', '''                            Button("移除") {
                                if Self.musicCoreURLs.contains(index.url) { indexOffered = true }
                                manager.removeIndex(index.url)
                            }''')

sheetFile = "Features/Pages/PlatformLoginSheet.swift"
replace(sheetFile, "    if login.methods.count > 1 {", "    if !webOnly && login.methods.count > 1 {")
replace(sheetFile, "    let addsAccount: Bool\n    @ObservedObject var session: PlatformLoginSession\n    @ObservedObject var login: PlatformQRLogin\n\n    var body:", "    let addsAccount: Bool\n    @ObservedObject var session: PlatformLoginSession\n    @ObservedObject var login: PlatformQRLogin\n    var webOnly = false\n\n    var body:")
loginFile = "Features/Shared/PlatformLoginSession.swift"
replace(loginFile, "    private var attempt: Attempt?", """    #if os(iOS)
    var musicCoreSave: ((MusicProvider, PlatformQRLogin.Confirmed) throws -> Void)?
    #endif
    private var attempt: Attempt?""")
replace(loginFile, "            if addsAccount {", """            #if os(iOS)
            if let musicCoreSave {
                try Task.checkCancellation()
                guard attempt?.provider == provider, attempt?.login === login else { throw CancellationError() }
                try musicCoreSave(provider, confirmed)
                isFinished = true
                return
            }
            #endif
            if addsAccount {""")

# Never start the account-specific Qishui lookup for a playback request.
replace(audio, "scriptInfo: [String: Any]? = nil) async throws -> CustomSourceResults.Found",
        "scriptInfo: [String: Any]? = nil, forDownload: Bool = false) async throws -> CustomSourceResults.Found")
replace(audio, "query: query, scriptInfo: state.info).stream",
        "query: query, scriptInfo: state.info, forDownload: allowsDownloadOnly).stream")
replace(audio, "MusicCoreSource.ask(pin, query: query)",
        "MusicCoreSource.ask(pin, query: query, forDownload: forDownload)")
replace(picker, "let found = try await CustomAudioSource.ask(pin, backend: backend, query: query)",
        "let found = try await CustomAudioSource.ask(pin, backend: backend, query: query, forDownload: allowsDownloadOnly)")
replace(download, "CustomAudioSource.ask(pin, backend: .musicCore, query: query)",
        "CustomAudioSource.ask(pin, backend: .musicCore, query: query, forDownload: true)")

# A web-only failure during playback must not suppress the later download
# account lookup for the duration of the shared failure cache.
replace(audio, "                    CustomSourceResults.shared.record(query, pin, .failed(reason))",
        """                    #if os(iOS)
                    if !forDownload && pin.sourceID == MusicCoreSource.id && pin.platform == "qs" { return }
                    #endif
                    CustomSourceResults.shared.record(query, pin, .failed(reason))""")
exec(compile((overlay / "quality.py").read_text(), "quality.py", "exec"))

# A cancelled download sheet releases its subscription. Script and playback
# requests keep Coda's original detached behaviour.
replace(audio, "        return try await waitDetached(request)", """        #if os(iOS)
        if forDownload, case .musicCore = backend {
            return try await withTaskCancellationHandler {
                try await waitDetached(request)
            } onCancel: { request.cancel() }
        }
        #endif
        return try await waitDetached(request)""")
replace(results, "        case .failed: expiry = now.addingTimeInterval(Self.failureLifetime)", """        case .failed:
            #if os(iOS)
            if pin.sourceID == MusicCoreSource.id {
                if case .found? = self.outcome(query, pin) { return }
                expiry = now.addingTimeInterval(30)
            } else {
                expiry = now.addingTimeInterval(Self.failureLifetime)
            }
            #else
            expiry = now.addingTimeInterval(Self.failureLifetime)
            #endif""")

# Keep Coda's existing script cache. Only MusicCore downloads need a
# separate namespace because playback and downloads ask different APIs.
replace(results, "    static let shared = CustomSourceResults()", """    static let shared = CustomSourceResults()
    static let downloads = CustomSourceResults()

    static func cache(_ pin: CustomSourcePin, download: Bool) -> CustomSourceResults {
        #if os(iOS)
        if download && pin.sourceID == MusicCoreSource.id { return downloads }
        #endif
        return shared
    }""")
replace(results, "    private struct Key: Hashable {", """    private struct Key: Hashable {
        let nativeQuery: AudioSourceQuery?""")
replace(results, "        Key(song: song(query), sourceID:", """        #if os(iOS)
        let native = pin.sourceID == MusicCoreSource.id ? query : nil
        #else
        let native: AudioSourceQuery? = nil
        #endif
        return Key(nativeQuery: native, song: song(query), sourceID:""")
replace(results, "!(key.song == song && key.sourceID", "!(key.song == song && (key.nativeQuery == nil || key.nativeQuery == query) && key.sourceID")
replace(audio, "                (CustomSourceResults.shared.outcome(query, pin), CustomSourceResults.shared.hasFailedPlaying(query, pin),",
"""                let cache = CustomSourceResults.cache(pin, download: allowsDownloadOnly)
                return (cache.outcome(query, pin), cache.hasFailedPlaying(query, pin),""")
for outcome in [".found(answer)", ".failed(reason)"]:
    replace(audio, f"CustomSourceResults.shared.record(query, pin, {outcome})",
            f"CustomSourceResults.cache(pin, download: forDownload).record(query, pin, {outcome})")
replace(picker, "        observers.append(CustomSourceResults.shared.$revision.dropFirst()", """        if allowsDownloadOnly {
            observers.append(CustomSourceResults.downloads.$revision.dropFirst()
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() })
        }
        observers.append(CustomSourceResults.shared.$revision.dropFirst()""")
replace(picker, "        let results = CustomSourceResults.shared\n", "")
replace(picker, "                        var row = Row(pin: pin,", """                        let results = CustomSourceResults.cache(pin, download: allowsDownloadOnly)
                        var row = Row(pin: pin,""")
for call in ['found(query, pin)?.musicCore', 'outcome(query, pin) == nil', 'record(query, pin, .failed(String(localized: "未在该平台找到这首歌")))']:
    replace(picker, 'CustomSourceResults.shared.' + call, 'CustomSourceResults.cache(pin, download: allowsDownloadOnly).' + call)
replace(picker, 'CustomSourceResults.shared.found(query, row.pin)', 'CustomSourceResults.cache(row.pin, download: true).found(query, row.pin)')
replace(download, 'CustomSourceResults.shared.found(query, pin), known.musicCore', 'CustomSourceResults.downloads.found(query, pin), known.musicCore')
