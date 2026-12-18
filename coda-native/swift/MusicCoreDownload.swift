// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import CryptoKit
import MusicCore

enum MusicCoreDownload {
    private struct Plan: Decodable {
        let Digest: String
        let Count: Int
        let Headers: [String: String]
    }

    static func resource(_ offer: MusicCoreOffer, track: Track, url: URL, scope: String,
                         pin: CustomSourcePin) throws -> OfflineAudioResource {
        guard let format = offer.format, offer.Size > 0 else { throw OfflineAudioError.invalidResource }
        let plan = try? JSONDecoder().decode(Plan.self, from: Data(ProbeBackgroundPlan(offer.Ticket, url.absoluteString).utf8))
        let identity = OfflineAudioIdentity(accountScope: scope, trackID: track.id, source: CustomSourceDownload.source,
                                            quality: offer.quality.rawValue, format: format, contentMD5: plan?.Digest ?? "")
        let descriptor = OfflineAudioDescriptor(identity: identity, byteCount: offer.Size, duration: track.duration)
        try descriptor.validate()
        var resource = OfflineAudioResource(descriptor: descriptor, url: url)
        resource.musicCoreTicket = plan == nil ? offer.Ticket : nil
        resource.musicCoreHeaders = plan?.Headers
        resource.musicCoreFile = MusicCoreFile(platform: pin.platform, token: pin.token, prefix: offer.Prefix,
                                               count: plan?.Count ?? 0, size: offer.Size)
        return resource
    }

    static func verify(_ file: URL, match: MusicCoreFile) throws {
        guard match.count > 0, match.count <= 32768 else { throw OfflineAudioError.invalidResource }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: match.count), bytes.count == match.count else {
            throw OfflineAudioError.incomplete
        }
        let prefix = SHA256.hash(data: bytes).prefix(12).map { String(format: "%02x", $0) }.joined()
        guard prefix == match.prefix else { throw OfflineAudioError.changedResource }
    }
    private struct Progress: Decodable {
        let Status: String
        let Bytes, Total: Int64
    }

    /// The same segmented byte transfer the iOS probe used. Coda still owns
    /// cancellation, available space, decode validation and the offline copy.
    @MainActor static func receive(ticket: String, directory: URL, format: OfflineAudioFormat,
                                   report: (Int64, Int64) async throws -> Void) async throws -> URL {
        try Task.checkCancellation()
        guard ticket.utf8.count == 32, ticket.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw OfflineAudioError.invalidResource
        }
        let status = ProbeBegin(ticket, directory.path)
        guard status == "running" else { throw MusicCoreError(status: status) }
        defer { ProbeCancel(ticket); ProbeForget(ticket) }
        while true {
            try Task.checkCancellation()
            let progress = try JSONDecoder().decode(Progress.self, from: Data(ProbeProgress(ticket).utf8))
            try await report(progress.Bytes, progress.Total)
            switch progress.Status {
            case "ok":
                let file = directory.appendingPathComponent(ticket + "." + format.rawValue)
                return file
            case "running": try await Task.sleep(nanoseconds: 200_000_000)
            default:
                var failure = MusicCoreError(status: progress.Status)
                failure.transferFailure = ["size", "checksum", "changed", "http404", "http410", "http416", "http500", "http502", "http503", "http504"].contains(progress.Status)
                throw failure
            }
        }
    }
}
#endif
