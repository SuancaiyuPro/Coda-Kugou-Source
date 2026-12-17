
// Integration tests run inside CodaIOSCoreTests on an isolated simulator.
#if os(iOS)
import AVFoundation
import Testing
@testable import CodaCore

@Suite("Coda native music integration", .serialized)
@MainActor struct MusicCoreIntegrationTests {
    @Test func registrationAndQR() async throws {
        MCPlatform.install()
        let active = MCSite.enabled
        #expect(active.count == 6)
        #expect(active.filter { $0.supportsQR }.count == 3)
        for site in MCSite.allCases {
            let p = site.provider
            #expect(p.supports(.searchSongs))
            #expect(p.supports(.playback))
            #expect(p.supports(.audioQualities))
            #expect((p.platform.makeQRLogin() is MCLogin) == site.supportsQR)
            #expect(p.platform.sessionCredentials.isEmpty)
        }
        do {
            _ = try await MCBridge.search(.kuwo, "")
            Issue.record("Empty search should be rejected before network access")
        } catch { #expect(error is MCError) }
        print("PASS MC six platforms, three QR entry points and Go bridge")
    }

    @Test func originalIDsAndTiers() async throws {
        let hit = MCHit(ID: "ID.123", Title: "测试歌曲", Artist: "模拟歌手", Album: "测试", Cover: nil, Seconds: 6)
        let song = hit.song(.kuwo)
        let track = Track(id: -827, song: song, artists: [.init(id: 0, name: hit.Artist)], album: .init(id: 0, name: hit.Album, picUrl: nil))
        let query = AudioSourceQuery(track: track)
        let matched = try await MCBridge.recording(query, on: .kuwo)
        #expect(matched.key == hit.ID)
        let pin = try MCDownload.Choice(recording: matched, requested: "hires", quality: "exhigh", format: "mp3", trackID: track.id).pin()
        let data = try #require(Data(base64Encoded: pin.token))
        let copy = try JSONDecoder().decode(MCDownload.Choice.self, from: data)
        #expect(copy.recording.key == hit.ID)
        #expect(copy.requested == "hires" && copy.quality == "exhigh")
        let value = MCOffer(Status:"ok", Ticket:"opaque", Prefix:"first", Format:"mp3", Quality:"high",
                            Size:2_400_000, Seconds:60, Rate:0, Bits:0, Kbps:320)
        #expect(value.quality == .exhigh)
        #expect(value.fingerprint == "first-2400000")
        #expect(!String(decoding: data, as: UTF8.self).contains("opaque"))
        print("PASS MC platform ID, quality mapping, persistent queue payload")
    }

    @Test func offlineRoundTrip() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("example.wav")
        do {
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100)!
            buf.frameLength = 44100
            for i in 0..<44100 { buf.floatChannelData![0][i] = Float(0.05*sin(Double(i)*2.0*Double.pi*440.0/44100.0)) }
            let writer = try AVAudioFile(forWriting: file, settings: fmt.settings)
            for _ in 0..<6 { try writer.write(from: buf) }
        }
        let size = Int64(try Data(contentsOf: file).count)
        let identity = OfflineAudioIdentity(accountScope: "test:guest", trackID: -827, source: CustomSourceDownload.source,
                                            quality: "standard", format: .wav, contentMD5: "")
        let long = OfflineAudioDescriptor(identity: identity, byteCount: size, duration: 120)
        do {
            try OfflineAudioValidator.validate(url: file, descriptor: long)
            Issue.record("Unexpected acceptance of a preview")
        } catch { #expect((error as? OfflineAudioError) == .invalidAudio) }
        let store = OfflineStore(directory: dir.appendingPathComponent("store"), minimumFreeBytes: 0)
        let complete = OfflineAudioDescriptor(identity: identity, byteCount: size, duration: 6)
        try await store.importDownload(at: file, descriptor: complete)
        try await store.retain(id: identity.id, owner: "single:-827")
        let offline = try await store.playableCopies(accountScope: "test:guest", trackID: -827)
        let audio = try #require(offline.first)
        let decoded = try AVAudioFile(forReading: audio.url)
        #expect(decoded.length == 44100 * 6)
        print("PASS MC Coda offline WAV import and reopen, preview rejected")
    }
}
#endif
