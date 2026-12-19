// SPDX-License-Identifier: AGPL-3.0-only
// Minimal model fixtures for the actual patched CustomSourceResults.
import Foundation
import Combine
struct AudioSourceQuery: Hashable {
    let title = "Demo", artists = ["Singer"], durationMS = 210100
    let id: Int
    let album: String
}
struct CustomSourcePin: Hashable {
    let sourceID: String
    let platform = "wy", token = "320k"
}
struct AudioSourceStream: Equatable { let url: URL }
enum OfflineAudioFormat { case mp3 }
struct MusicCoreOffer: Equatable {}
enum MusicCoreSource {
    static let id = "local.musiccore"
    static func isFresh(_ offer: MusicCoreOffer) -> Bool { true }
}
@main struct CacheTests {
    @MainActor static func main() {
        let pin = CustomSourcePin(sourceID: MusicCoreSource.id)
        let play = CustomSourceResults.cache(pin, download: false)
        let download = CustomSourceResults.cache(pin, download: true)
        let a = AudioSourceQuery(id: 101, album: "A")
        let b = AudioSourceQuery(id: 202, album: "A")
        let c = AudioSourceQuery(id: 101, album: "B")
        let answer = CustomSourceResults.Found(stream: AudioSourceStream(url: URL(string: "https://example.org/song")!), elapsed: 0)
        play.record(a, pin, .found(answer))
        precondition(download.outcome(a, pin) == nil)
        download.record(a, pin, .found(answer))
        precondition(download.outcome(b, pin) == nil && download.outcome(c, pin) == nil)
        play.markUnplayable(a, pin, wholePlatform: true)
        precondition(play.found(a, pin) == nil && download.found(a, pin) == answer)
        download.clear(sourceID: pin.sourceID, platform: pin.platform)
        precondition(download.outcome(a, pin) == nil)
        let legacy = CustomSourcePin(sourceID: "other")
        precondition(CustomSourceResults.cache(legacy, download: true) === play)
        print("MusicCore cache isolation tests passed")
    }
}
