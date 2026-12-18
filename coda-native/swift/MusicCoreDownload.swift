// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import MusicCore

enum MusicCoreDownload {
    static func resource(_ offer: MusicCoreOffer, track: Track, url: URL, scope: String) throws -> OfflineAudioResource {
        guard let format = offer.format, offer.Size > 0 else { throw OfflineAudioError.invalidResource }
        let identity = OfflineAudioIdentity(accountScope: scope, trackID: track.id, source: CustomSourceDownload.source,
                                            quality: offer.quality.rawValue, format: format, contentMD5: "")
        let descriptor = OfflineAudioDescriptor(identity: identity, byteCount: offer.Size, duration: track.duration)
        try descriptor.validate()
        return OfflineAudioResource(descriptor: descriptor, url: url, musicCoreTicket: offer.Ticket)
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
            default: throw MusicCoreError(status: progress.Status)
            }
        }
    }
}
#endif
