// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A waiting caller owns a subscription, never the whole shared request.
actor MusicCoreProbePool<Key: Hashable & Sendable, Value: Sendable> {
    private struct Work {
        let id: UUID
        let site: String
        let resolve: @Sendable () async throws -> Value
        var listeners: [UUID: CheckedContinuation<Value, Error>]
        var task: Task<Void, Never>?
    }
    private let limit: Int
    private let perSite: Int
    private var jobs: [Key: Work] = [:]
    private var queue: [Key] = []
    private var running: [UUID: String] = [:]

    init(limit: Int = 6, perSite: Int = 2) {
        precondition(limit > 0 && perSite > 0)
        self.limit = limit
        self.perSite = perSite
    }

    func run(_ key: Key, site: String,
             resolve: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let listener = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if jobs[key] == nil {
                    jobs[key] = Work(id: UUID(), site: site, resolve: resolve, listeners: [:])
                    queue.append(key)
                }
                jobs[key]?.listeners[listener] = continuation
                drain()
            }
        } onCancel: {
            Task { await self.cancel(key, listener) }
        }
    }

    private func cancel(_ key: Key, _ listener: UUID) {
        guard let continuation = jobs[key]?.listeners.removeValue(forKey: listener) else { return }
        continuation.resume(throwing: CancellationError())
        guard jobs[key]?.listeners.isEmpty == true else { return }
        queue.removeAll { $0 == key }
        // Keep accounting for a synchronous native call until it actually returns.
        jobs.removeValue(forKey: key)?.task?.cancel()
    }

    private func drain() {
        while running.count < limit, let i = queue.firstIndex(where: { key in
            guard let work = jobs[key] else { return false }
            let cap = work.site == "qs" ? 1 : perSite
            return running.values.filter { $0 == work.site }.count < cap
        }) {
            let key = queue.remove(at: i)
            guard let work = jobs[key] else { continue }
            let id = work.id, resolve = work.resolve
            running[id] = work.site
            jobs[key]?.task = Task {
                let result: Result<Value, Error>
                do {
                    try Task.checkCancellation()
                    result = .success(try await resolve())
                } catch { result = .failure(error) }
                running[id] = nil
                if jobs[key]?.id == id, let completed = jobs.removeValue(forKey: key) {
                    for subscriber in completed.listeners.values { subscriber.resume(with: result) }
                }
                drain()
            }
        }
    }
}

/// Keep only the ID or a short-lived miss, never an entire search response.
struct MusicCoreMatchCache<Key: Hashable> {
    struct Entry {
        let id: String?
        let expiry: Date
    }
    private var values: [Key: Entry] = [:]
    private let capacity: Int
    init(capacity: Int = 128) { precondition(capacity > 0); self.capacity = capacity }

    mutating func lookup(_ key: Key, now: Date = Date()) -> Entry? {
        guard let entry = values[key], entry.expiry > now else { values[key] = nil; return nil }
        return entry
    }

    mutating func store(_ id: String?, for key: Key, now: Date = Date()) {
        if values.count >= capacity {
            values = values.filter { $0.value.expiry > now }
            if values.count >= capacity, values[key] == nil,
               let oldest = values.min(by: { $0.value.expiry < $1.value.expiry }) {
                values[oldest.key] = nil
            }
        }
        values[key] = Entry(id: id, expiry: now.addingTimeInterval(id == nil ? 30 : 300))
    }
}
