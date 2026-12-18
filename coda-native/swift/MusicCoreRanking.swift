// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

enum MusicCoreRanking {
    static func precedes(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        lhs.lexicographicallyPrecedes(rhs)
    }

    static func score(rank: Int, bits: Int, rate: Int, kbps: Int) -> [Int] {
        [rank, bits, rate, kbps]
    }

    // The next nominal tier might still beat a downgraded offer.
    static func needsProbe(best: Int?, next: Int) -> Bool {
        guard let best else { return true }
        return best <= next
    }

    static func fingerprint(prefix: String, size: Int64, format: String, platform: String) -> String? {
        guard size > 0, !prefix.isEmpty else { return nil }
        // Kuwo can supply only 42 bytes of FLAC metadata during probing.
        // Avoid merging that short sample with unrelated platforms.
        let scope = platform == "kw" && format == "flac" ? platform : ""
        return "\(scope)|\(format)|\(size)|\(prefix)"
    }

    static func alternateKeyword(title: String, original: String) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count >= 2, title.count <= 80, title != original else { return nil }
        return title
    }
}
