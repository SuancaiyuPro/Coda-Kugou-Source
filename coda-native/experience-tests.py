"""Run pure upstream logic against small, deterministic inputs without network or microphone."""
from pathlib import Path
import sys
core = Path(sys.argv[1]) / 'Sources/Coda/Core'
print((core/'System/DisplayRefreshPolicy.swift').read_text())
print('''
struct RecognizedSong { let title, artist: String }
enum Provider: String { case a, b }
struct Artist { let name: String }
struct Track {
    let provider: Provider
    let id: Int
    let name: String
    let artists: [Artist] = []
    let artistNames = "Artist"
}
enum MergedCollectionSortMode { case interleaved, platformOrder, trackTitle }
struct MergedPlaylistTrackBucket { let tracks: [Track] }
enum FeatureTests {
''')
for file, start, end in [
        ('Storage/MergedCollectionStore.swift','nonisolated static func mergeTracks(', '// MARK: - Credential-Free Local Persistence'),
        ('Recognition/SongRecognitionService.swift','nonisolated static func mergeMatches(', '// MARK: - Local File Dual Sampling')]:
    code=(core/file).read_text()
    print(code[code.index(start):code.index(end)])
print(r'''
}
func rate(_ max: Int, eco: Bool = false, hot: Bool = false) -> Int {
    DisplayRefreshPolicy.cadence(for: .interactive, displayMaxFPS: max, appLowPowerMode: eco,
        systemLowPowerMode: false, thermalState: hot ? .serious : .nominal).preferredFPS
}
precondition(rate(120) == 120 && rate(60) == 60)
precondition(rate(120, eco: true) == 30 && rate(120, hot: true) == 30)
let one = Track(provider: .a, id: 1, name: "Song")
let two = Track(provider: .b, id: 1, name: "song")
let live = Track(provider: .b, id: 2, name: "Song (Live)")
let buckets = [MergedPlaylistTrackBucket(tracks: [one,one]), MergedPlaylistTrackBucket(tracks: [two,live])]
precondition(FeatureTests.mergeTracks(buckets: buckets, dedupSameSong: true, sortMode: .interleaved).map(\.id) == [1,2])
precondition(FeatureTests.mergeTracks(buckets: buckets, dedupSameSong: false, sortMode: .platformOrder).count == 3)
let sh = RecognizedSong(title: "Song", artist: "Artist")
let cover = RecognizedSong(title: "Song (Cover)", artist: "Other")
precondition(FeatureTests.mergeMatches(shazamHit: sh, neteaseHits: [cover,sh]).map(\.title) == ["Song","Song (Cover)"])
precondition(FeatureTests.mergeMatches(shazamHit: nil, neteaseHits: [cover]).count == 1)
precondition(FeatureTests.mergeMatches(shazamHit: sh, neteaseHits: []).count == 1)
print("Experience tests passed")
''')
