// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

enum MusicCoreNaming {
    static let key = "musiccore.fileTemplate"
    static let standard = "{歌手} - {歌名}"

    static func name(_ template: String, title: String, artist: String, album: String,
                     platform: String, quality: String) -> String {
        let values = ["{歌名}": title, "{歌手}": artist, "{专辑}": album,
                      "{平台}": platform, "{音质}": quality]
        let fallback = artist.isEmpty ? title : artist + " - " + title
        var rest = template.prefix(200)
        var value = ""
        var hasTitle = false
        while !rest.isEmpty {
            if rest.first == "{", let end = rest.firstIndex(of: "}") {
                let token = String(rest[...end])
                guard let text = values[token] else { return fallback }
                value += text
                hasTitle = hasTitle || token == "{歌名}"
                rest = rest[rest.index(after: end)...]
            } else {
                value.append(rest.removeFirst())
            }
        }
        guard hasTitle else { return fallback }
        return value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-·_")))
    }
}
