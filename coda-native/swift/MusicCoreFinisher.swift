// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import CryptoKit
import ImageIO
import AVFoundation
import MusicCore

struct MusicCoreSpecs: Codable, Sendable {
    let Codec: String
    let Rate, Bits, Channels, Kbps, Millis: Int

    var summary: String {
        var items = [Codec]
        if Rate > 0 { items.append(String(format: "%g kHz", Double(Rate) / 1000)) }
        if Bits > 0 { items.append("\(Bits) bit") }
        if Channels > 0 { items.append("\(Channels) 声道") }
        if Kbps > 0 { items.append("\(Kbps) kbps") }
        return items.joined(separator: " · ")
    }

    func compatible(_ other: MusicCoreSpecs) -> Bool {
        Codec == other.Codec && Rate == other.Rate && Bits == other.Bits &&
        Channels == other.Channels && abs(Millis - other.Millis) <= 100
    }
}

struct MusicCoreTags: Encodable, Sendable {
    let title, artist, album, lyrics: String
}

// One writer limits peak memory. The downloaded file remains untouched until
// the private tagged copy passes the store's full decode and checksum checks.
actor MusicCoreFinisher {
    static let shared = MusicCoreFinisher()
    struct Output: Sendable {
        let url: URL
        let descriptor: OfflineAudioDescriptor
        let specs: MusicCoreSpecs?
        let tagged: Bool
    }

    private func digest(_ url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = Insecure.MD5()
        while let bytes = try input.read(upToCount: 262144), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func cover(_ bytes: Data, to url: URL) {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 1000]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let sink = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(sink, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        if !CGImageDestinationFinalize(sink) { try? FileManager.default.removeItem(at: url) }
    }

    private func specs(_ url: URL) -> MusicCoreSpecs? {
        if let value = try? JSONDecoder().decode(MusicCoreSpecs.self, from: Data(ProbeFileSpecs(url.path).utf8)) { return value }
        guard let audio = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = audio.fileFormat.streamDescription.pointee
        guard fmt.mSampleRate > 0 else { return nil }
        let id = fmt.mFormatID.bigEndian
        let code = withUnsafeBytes(of: id) { String(decoding: $0, as: UTF8.self) }
        return MusicCoreSpecs(Codec: code.trimmingCharacters(in: .whitespaces).uppercased(),
                              Rate: Int(fmt.mSampleRate), Bits: Int(fmt.mBitsPerChannel), Channels: Int(fmt.mChannelsPerFrame),
                              Kbps: 0, Millis: Int(Double(audio.length) * 1000 / fmt.mSampleRate))
    }

    func prepare(_ input: URL, descriptor: OfflineAudioDescriptor, folder: URL, tags: MusicCoreTags,
                 artwork: Data?, embed: Bool) throws -> Output {
        try Task.checkCancellation()
        let id = descriptor.identity
        let ext = id.format.rawValue
        let fm = FileManager.default
        guard let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == descriptor.byteCount else { throw OfflineAudioError.incomplete }
        let original = try digest(input)
        guard id.contentMD5.isEmpty || original == id.contentMD5.lowercased() else { throw OfflineAudioError.checksumMismatch }
        func updated(_ count: Int, _ md5: String) -> OfflineAudioDescriptor {
            let identity = OfflineAudioIdentity(accountScope: id.accountScope, trackID: id.trackID,
                source: id.source, quality: id.quality, format: id.format, contentMD5: md5)
            return OfflineAudioDescriptor(identity: identity, byteCount: Int64(count), duration: descriptor.duration)
        }
        let file = folder.appendingPathComponent("track." + ext)
        let raw = updated(size, original)
        guard embed, ["mp3","flac","m4a"].contains(ext) else {
            return Output(url: input, descriptor: raw, specs: specs(input), tagged: false)
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try fm.copyItem(at: input, to: file)
        } catch {
            return Output(url: input, descriptor: raw, specs: nil, tagged: false)
        }
        let before = specs(file)
        let fallback = Output(url: input, descriptor: raw, specs: before, tagged: false)
        guard let before else { return fallback }
        try Task.checkCancellation()
        if let artwork { cover(artwork, to: folder.appendingPathComponent("cover.jpg")) }
        guard let data = try? JSONEncoder().encode(tags),
              ProbeWriteMetadata(folder.path, ext, String(decoding: data, as: UTF8.self)),
              let after = specs(file), before.compatible(after),
              let count = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count > 0, abs(count - size) < 32 * 1024 * 1024 else { return fallback }
        return Output(url: file, descriptor: updated(count, try digest(file)), specs: after, tagged: true)
    }
}
#endif
