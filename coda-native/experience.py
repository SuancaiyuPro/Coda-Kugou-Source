"""Selective integration of 91vrvd/Coda. Run on the patched source checkout."""
import sys, shutil
from pathlib import Path
root, vendor = map(Path, sys.argv[1:])
src = root/'Sources/Coda'
def edit(path,old,new,n=1):
    p=src/path
    s=p.read_text()
    if s.count(old)!=n: raise ValueError((p,old,s.count(old)))
    p.write_text(s.replace(old,new))
def port(directory,name):
    path=Path(directory)/(name+'.swift')
    p=src/path
    p.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(vendor/path,p)
    return path
r='Core/Recognition'
for name in ['NeteaseAudioFingerprint','MacSystemAudioCapture']:
    port(r,name)
gen=port(r,'NeteaseAudioFingerprintGenerator')
edit(gen,'CodaResourceBundle.current?.url','Bundle.module.url',2)
fingerprints=vendor/r/'AudioFingerprint'
for file in ['afp.js','afp.wasm.js','NeteaseAPI-LICENSE.txt','NeteaseAudioFingerprint-NOTICE.txt']:
    dest=src/r/'AudioFingerprint'/file
    dest.parent.mkdir(exist_ok=True)
    shutil.copyfile(fingerprints/file,dest)
edit(root.resolve()/'Package.swift','.copy("Features/Home/QishuiModeIcons"),','.copy("Core/Recognition/AudioFingerprint"),\n                .copy("Features/Home/QishuiModeIcons"),')
song=port(r,'SongRecognitionService')
p=src/song
s=p.read_text()
s=s[:s.index('    func recognizeCurrentPlayingTrack()')]+s[s.index('    func recognizeAudioFile(at url: URL)'):]
p.write_text('import Combine\n'+''.join(line for line in s.splitlines(True) if not any(k in line for k in ['StemMixerPlayer.shared','NowPlayingManager.shared','"geolocation":','forHTTPHeaderField: "User-Agent"'])))
edit(song,'KaraokeAudioEngine.shared.requestMicrophonePermission()', 'AVCaptureDevice.requestAccess(for: .audio)')
for error in ['未检测到可用的麦克风设备','启动麦克风失败','无法开启录音会话']:
    edit(song,'self.phase = .failed("'+error,'self.teardownAudioOnly()\n                    self.phase = .failed("'+error)
edit('../iOS&iPadOS/Config/Info.plist','<key>CADisableMinimumFrameDurationOnPhone</key>', '''<key>NSMicrophoneUsageDescription</key>
    <string>听歌识曲时采集周围声音，生成指纹并发送给网易云和 Shazam 进行匹配。</string>
    <key>CADisableMinimumFrameDurationOnPhone</key>''')
policy=port('Core/System','DisplayRefreshPolicy')
edit(policy,'let settings = SettingsManager.shared\n        let appLowPower = settings.lowPowerMode || !settings.enhancedFeaturesEnabled','let appLowPower = UserDefaults.standard.bool(forKey: "mc.lowPower")')
player='Features/Player'
fluid=port(player,'NowPlayingFluidBackground')
edit(fluid,'@ObservedObject private var settings = SettingsManager.shared','@AppStorage("mc.lowPower") private var lowPower = false')
edit(fluid,'settings.lowPowerMode','lowPower')
p=src/port(player,'RippleCoverTransition')
s=p.read_text()
i=s.index('    @MainActor\n    static func fromSettings')
p.write_text(s[:i]+s[s.index('\n}',i):])
# Move the reveal and refraction together. Both endpoints are undistorted.
ripple = player+'/RippleCoverTransition.swift'
edit(ripple, 'min(0.45, rippleDuration)', 'rippleDuration')
edit(ripple, '''float safeSpeed = max(fabs(u.speed), 0.0001);
        float delay = distance / safeSpeed;
        float t = max(0.0, u.time - delay);
        float rippleAmount = u.amplitude * sin(u.frequency * t) * exp(-u.decay * t);
        float2 direction = distance > 0.0001 ? (delta / distance) : float2(0.0);
        float2 samplePosition = position + rippleAmount * direction;
        float2 sampleUV = samplePosition / u.size;
        float safeDuration = max(u.revealDuration, 0.0001);
        float progress = clamp(u.time / safeDuration, 0.0, 1.0);
        float radius = progress * u.maxRadius;
        float d = distance;
        float alpha = smoothstep(radius + u.feather, radius - u.feather, d);''', '''float progress = saturate(u.time / max(u.revealDuration, 0.001));
        float farthest = max(u.maxRadius - u.feather, 1.0);
        float edge = clamp(u.feather * 0.12, 2.0, farthest * 0.16 + 2.0);
        float radius = mix(-edge, farthest + edge, progress * (1.35 - 0.35 * progress));
        float behind = radius - distance;
        float alpha = smoothstep(-edge, edge, behind);
        float phase = max(behind, 0.0) / farthest;
        float wave = sin(u.frequency * phase) * exp(-u.decay * 2.2 * phase);
        float settle = 1.0 - smoothstep(0.72, 1.0, progress);
        float rippleAmount = u.amplitude * 0.48 * wave * settle;
        float2 direction = delta / max(distance, 1.0);
        float2 sampleUV = (position + direction * rippleAmount) / u.size;''')
edit(ripple, '0.3 * (rippleAmount / safeAmplitude)', '0.14 * (rippleAmount / safeAmplitude)')
edit(player+'/KaraokeLyricLine.swift','CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)','DisplayRefreshPolicy.currentCadence(for: .interactive).frameRateRange',2)
edit('Features/LiquidGlassTabBarMotion.swift','max(60, min(120, UIScreen.main.maximumFramesPerSecond))','DisplayRefreshPolicy.currentCadence(for: .interactive).preferredFPS')
window='Features/IOSMainWindow.swift'
edit(window,'public struct IOSMainWindow: View {',r'''public struct IOSMainWindow: View {
    @AppStorage("mc.collapse") private var mcCollapse = true
    @Environment(\.accessibilityReduceMotion) private var mcReduce''')
edit(window,'.tabBarMinimizeBehavior(.never)','.tabBarMinimizeBehavior(mcCollapse && !mcReduce ? .onScrollDown : .never)')
art=player+'/NowPlayingPortraitArtwork.swift'
edit(art,'let isPlaying: Bool','let isPlaying: Bool\n    var trackID: Int? = nil\n    var artworkURL: URL? = nil')
edit(art,'.clipShape(RoundedRectangle','.overlay { MCRippleLayer(image: image, trackID: trackID, url: artworkURL) }\n            .clipShape(RoundedRectangle')
edit(player+'/NowPlayingView.swift','isArtworkPage: expanded, isPlaying: player.isPlaying)','isArtworkPage: expanded, isPlaying: player.isPlaying, trackID: player.currentTrack?.id, artworkURL: currentArtworkURL)')
m=port('Core/Storage','MergedCollectionStore')
p=src/m
s=p.read_text().replace('SettingsManager.shared','MCCollectionOptions.shared').replace('.dropFirst()', '.dropFirst().receive(on: DispatchQueue.main)')
p.write_text('import CryptoKit\n'+s)
edit(m,'private static var storageDirectory: URL {',r'''private static var scope: String {
        let mode = AggregateMode.shared
        let ids = mode.providers.map { $0.rawValue + ":" + (mode.userID(of: $0) ?? "") }.sorted()
        return SHA256.hash(data: Data(ids.joined(separator: "|").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var owner = MergedCollectionStore.scope
    private func checkOwner() {
        guard owner != Self.scope else { return }
        owner = Self.scope
        activeSyncTask?.cancel()
        syncGeneration &+= 1
        isSyncing = false
        cachedBucketsByKey = [:]
        selection = .init()
        tracks = []
        activeSources = []
        lastSyncedAt = nil
        lastError = nil
        lastSyncedSourceSignature = ""
        loadSelectionFromDisk()
        loadCacheFromDisk()
    }

    private static var storageDirectory: URL {''')
edit(m,'"Coda/MergedCollection"','"Coda/MergedCollection/" + scope')
edit(m,'func syncNow(force: Bool = true) async {','func syncNow(force: Bool = true) async {\n        checkOwner()')
edit(m,'let fetched = await Self.fetchAllPlaylists(sources)','let fetched = await Self.fetchAllPlaylists(sources)\n            self.checkOwner()')
edit(m,'''private func rebuildMergedTracksFromCache() {
        let sources = effectiveSelectedSources()
        let effective = sources.isEmpty ? activeSources : sources
        if !sources.isEmpty {
            activeSources = sources
        }''','''private func rebuildMergedTracksFromCache() {
        checkOwner()
        let effective = effectiveSelectedSources()
        activeSources = effective''')
for file in ['AccountStore','AggregateMode']:
    f='Core/Storage/'+file+'.swift'
    line=next(l for l in (src/f).read_text().splitlines() if 'try await MusicLibrary.likeTrack(id: trackID, like: like)' in l)
    edit(f,line,line+'\n            MergedCollectionStore.shared.scheduleAutoSync(force: true)')
pages='Features/Pages/'
edit(pages+'LibraryView.swift','if !aggregate.providers.isEmpty { AggregateLibrarySections() }','''#if os(iOS)
                MCCollectionButton().padding(.horizontal, phoneLayout.contentInset)
                #endif
                if !aggregate.providers.isEmpty { AggregateLibrarySections() }''')
edit(pages+'SearchView.swift','searchPage\n        .onSubmit(of: .search)','''searchPage
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .primaryAction) { MCRecognizeButton() } }
        #endif
        .onSubmit(of: .search)''')
p=src/pages/'SettingsView.swift'
p.write_text(p.read_text().replace('SettingsPageForm {','''SettingsPageForm {
            #if os(iOS)
            MCExperienceSection()
            #endif''',1))
shutil.copyfile(Path(__file__).with_name('Experience.swift'),src/'Features/Experience.swift')

# Cancel an old probe even if the HTTP request completed after cancellation.
edit(song,'if let errMsg { lastNetworkError = errMsg }','guard !Task.isCancelled, self.sessionToken == token else { return }\n                    if let errMsg { lastNetworkError = errMsg }')
edit(song,'let token = sessionToken\n        let remaining', 'stop()\n        let token = sessionToken\n        let remaining')
edit(song,'try audioSession.setActive(true)\n                    self.didActivateAudioSession = true','self.didActivateAudioSession = true\n                    try audioSession.setActive(true)')
edit(m,'account.$libraryRevision','''account.$sessionRevision
            .dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildMergedTracksFromCache()
                self?.scheduleAutoSync(force: true)
            }
            .store(in: &cancellables)

        account.$libraryRevision''')
edit(m,'func togglePlaylist(_ ref: MergedPlaylistRef) {','''func togglePlaylist(_ ref: MergedPlaylistRef) {
        guard owner == Self.scope else { rebuildMergedTracksFromCache(); return }''')
edit(m,'func resetToDefaultLikedOnly() {','func resetToDefaultLikedOnly() {\n        checkOwner()')
edit(m,'let effective = effectiveSelectedSources()\n        activeSources = effective','''let effective = effectiveSelectedSources()
        if effective.map(\\.id) != activeSources.map(\\.id) {
            activeSyncTask?.cancel()
            syncGeneration &+= 1
            isSyncing = false
        }
        activeSources = effective''')
edit(m,'if sources.isEmpty {\n            activeSources = []','''if sources.isEmpty {
            activeSyncTask?.cancel()
            syncGeneration &+= 1
            isSyncing = false
            activeSources = []''')
