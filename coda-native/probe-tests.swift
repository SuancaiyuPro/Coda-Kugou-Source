import Foundation

actor Meter {
    var peak = 0
    var count = 0
    var starts = 0
    var bySite: [String: Int] = [:]
    func measure(_ site: String) async throws -> Int {
        starts += 1
        count += 1
        peak = max(peak, count)
        bySite[site, default: 0] += 1
        precondition(count <= 3 && bySite[site]! <= (site == "qs" ? 1 : 2))
        defer { count -= 1; bySite[site]! -= 1 }
        try await Task.sleep(nanoseconds: 30_000_000)
        return 42
    }
}

@main struct ProbeTests {
    static func main() async throws {
        let pool = MusicCoreProbePool<Int, Int>(limit: 3)
        let meter = Meter()
        try await withThrowingTaskGroup(of: Int.self) { group in
            for i in 0..<15 {
                let site = ["qs", "kg", "wy"][i % 3]
                group.addTask { try await pool.run(i, site: site) { try await meter.measure(site) } }
            }
            for try await result in group { precondition(result == 42) }
        }
        let peak = await meter.peak
        precondition(peak == 3)
        let first = Task { try await pool.run(30, site: "qs") { try await meter.measure("qs") } }
        let second = Task { try await pool.run(30, site: "qs") { try await meter.measure("qs") } }
        let pair = try await (first.value,second.value)
        let starts = await meter.starts
        precondition(pair.0 == 42 && pair.1 == 42 && starts == 16)
        let cancelled = Task { try await pool.run(50, site: "wy") { try await Task.sleep(nanoseconds: 2_000_000_000); return 0 } }
        await Task.yield()
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("cancel ignored") } catch is CancellationError {}
        let next = try await pool.run(50, site: "wy") { 7 }
        precondition(next == 7)
        let now = Date()
        var cache = MusicCoreMatchCache<String>(capacity: 2)
        cache.store(nil, for: "miss", now: now)
        cache.store("id", for: "song", now: now)
        precondition(cache.lookup("miss",now:now) != nil)
        precondition(cache.lookup("miss",now:now.addingTimeInterval(31)) == nil)
        precondition(cache.lookup("song",now:now.addingTimeInterval(299))?.id == "id")
        precondition(cache.lookup("song",now:now.addingTimeInterval(301)) == nil)
        for i in 1...3 { cache.store("ok",for:String(i),now:now.addingTimeInterval(Double(i))) }
        precondition(cache.lookup("1",now:now) == nil)
        print("MusicCore pool and match cache tests passed")
    }
}
