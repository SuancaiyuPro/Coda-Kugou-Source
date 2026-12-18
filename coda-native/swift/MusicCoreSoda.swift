// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import CryptoKit
import MusicCore

/// An isolated instance of the same installed plugin that confirmed the
/// MusicCore login. Never restore an account into Coda's active platform.
@MainActor
enum MusicCoreSoda {
    static func identity(_ platform: ScriptPlatform, script: Data) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hash = SHA256()
        hash.update(data: try encoder.encode(platform.manifest))
        hash.update(data: script)
        return Data(hash.finalize()).base64EncodedString()
    }

    static func loginIdentity() throws -> String {
        guard let platform = MusicProvider.qishui.platform as? ScriptPlatform else {
            throw MusicCoreError("请启用汽水插件")
        }
        let data = try Data(contentsOf: platform.runtime.directory.appendingPathComponent(platform.manifest.main))
        return try identity(platform, script: data)
    }

    static func resolve(id: String, tier: String, duration: Int64, version: UInt64) async throws -> MusicCoreOffer {
        let accounts = MusicCoreAccounts.shared
        guard try accounts.requestVersion(.soda) == version else { throw CancellationError() }
        let epoch = ProbeSessionVersion("soda")
        guard let platform = MusicProvider.qishui.platform as? ScriptPlatform,
              platform.has("playback.audio@1", "getAudioSource"), platform.has("auth@1", "restoreSession") else {
            throw MusicCoreError("网页仅提供试听，请启用支持登录的汽水音乐插件")
        }
        var fields = try accounts.sodaFields()
        let script = try Data(contentsOf: platform.runtime.directory.appendingPathComponent(platform.manifest.main))
        let fingerprint = try identity(platform, script: script)
        guard fields.removeValue(forKey: "plugin") == fingerprint, fields["userid"]?.isEmpty == false else {
            throw MusicCoreError("请在 MusicCore 中重新登录汽水音乐以更新下载凭证")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var manifest = platform.manifest
        manifest.main = "source.js"
        manifest.secrets = []
        try script.write(to: dir.appendingPathComponent(manifest.main))
        let runtime = PluginRuntime(manifest: manifest, directory: dir, dataDirectory: dir, legacyKeys: [])
        defer { runtime.stop() }
        let source = platform.source.id
        let level = tier == "high" ? "exhigh" : tier
        let media: JSONValue
        do {
            try await runtime.start()
            _ = try await runtime.invoke(source: source, capability: "auth@1", member: "restoreSession", [.from(fields)])
            try Task.checkCancellation()
            media = try await runtime.invoke(source: source, capability: "playback.audio@1", member: "getAudioSource",
                                             [.object(["id": .string(id)]), .string(level)], timeout: 30)
        } catch is CancellationError { throw CancellationError() }
        catch let error as PluginError where error.code == "auth-required" {
            throw MusicCoreError("汽水账号授权已失效，请在 MusicCore 中重新登录")
        } catch let error as PluginError where error.code == "no-stream" {
            throw MusicCoreError("汽水网页和账号均未返回可用的完整音频")
        } catch { throw MusicCoreError("汽水插件未能查询账号音频，请检查插件和登录状态") }
        try Task.checkCancellation()
        guard try accounts.requestVersion(.soda) == version else { throw CancellationError() }
        guard let url = media["url"]?.string, let length = media["durationMs"]?.int, length > 0 else {
            throw MusicCoreError("汽水账号未返回可验证的完整音频")
        }
        let encryption = media["encryption"]
        if let scheme = encryption?["scheme"]?.string, scheme != "qishui" { throw OfflineAudioError.invalidResource }
        let auth = encryption?["key"]?.string ?? ""
        return try await MusicCoreSource.read { ProbeSodaAccountOffer(url, auth, duration, Int64(length), epoch) }
    }
}
#endif
