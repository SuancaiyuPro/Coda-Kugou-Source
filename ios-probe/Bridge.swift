// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import MusicCore

let sourceNames = [ "netease": "网易云音乐", "qqmusic": "QQ 音乐", "kugou": "酷狗音乐",
                    "kuwo": "酷我音乐", "soda": "汽水音乐", "bilibili": "哔哩哔哩" ]

struct CheckRow: Decodable, Identifiable {
    let Name: String
    let ID: String
    let Passed: Bool
    var id: String { Name }
    var label: String { sourceNames[Name] ?? Name }
}
struct Report: Decodable {
    let Echo, System, CPU, Compiler: String
    let Checks: [CheckRow]
    var count: Int { Checks.filter { $0.Passed }.count }
}
struct Track: Decodable { let Title, Artist: String }
struct Results: Decodable { let Status: String; let Songs: [Track]? }

enum Bridge {
    static func check() -> Report? {
        let nonce = "音乐测试 🎧 " + UUID().uuidString
        let reply: String? = ProbeCheck(nonce)
        guard let json = reply?.data(using: .utf8),
              let r = try? JSONDecoder().decode(Report.self, from: json), r.Echo == nonce,
              r.Checks.count == sourceNames.count, Set(r.Checks.map { $0.Name }) == Set(sourceNames.keys)
        else { return nil }
        return r
    }
    static func search(_ source: String, _ word: String) -> Results {
        let reply: String? = ProbeSearch(source, word)
        guard let json = reply?.data(using: .utf8),
              let r = try? JSONDecoder().decode(Results.self, from: json)
        else { return Results(Status:"bridge", Songs:nil) }
        return r
    }
}
