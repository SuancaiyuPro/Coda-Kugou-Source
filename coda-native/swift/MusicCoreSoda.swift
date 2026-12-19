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

    static func loginIdentity(_ provider: MusicProvider = .qishui) throws -> String {
        guard let platform = provider.platform as? ScriptPlatform else {
            throw MusicCoreError("请启用对应的登录插件")
        }
        let data = try Data(contentsOf: platform.runtime.directory.appendingPathComponent(platform.manifest.main))
        return try identity(platform, script: data)
    }

    static func check(_ site: MusicCoreSite, _ saved: [String: String]) async throws -> String {
        let provider: MusicProvider
        let hosts: [String]
        switch site {
        case .netease:
            provider = .netease
            hosts = ["music.163.com", "interface.music.163.com", "interface3.music.163.com"]
        case .qqmusic:
            provider = .qq
            hosts = ["u.y.qq.com", "c.y.qq.com", "y.qq.com", "i.y.qq.com"]
        case .soda:
            provider = .qishui
            hosts = ["api.qishui.com", "beta-luna.douyin.com"]
        default: throw CancellationError()
        }
        guard provider.isAvailable, let platform = provider.platform as? ScriptPlatform else { return "已保存 · 请启用登录插件" }
        let script = try Data(contentsOf: platform.runtime.directory.appendingPathComponent(platform.manifest.main))
        var fields = saved
        guard fields.removeValue(forKey: "plugin") == (try identity(platform, script: script)) else {
            return "已保存 · 重新登录后可检测"
        }
        if site == .netease { fields = ["MUSIC_U": saved["music_u"] ?? ""] }
        guard platform.has("auth@1", "validate") || platform.has("auth@1", "getProfile") else {
            return "已保存 · 插件不支持检测"
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var manifest = platform.manifest
        manifest.main = "source.js"
        manifest.secrets = []
        // Intersect with installed permissions. Never let a remote signer
        // receive account headers, even if the plugin normally permits it.
        manifest.hosts = hosts.filter { platform.manifest.allows(host: $0) }
        manifest.permissions = manifest.permissions?.filter { $0 == "net" }
        try script.write(to: dir.appendingPathComponent(manifest.main))
        let runtime = PluginRuntime(manifest: manifest, directory: dir, dataDirectory: dir, legacyKeys: [], protocolClasses: [SodaRejectHTTP.self])
        defer { runtime.stop() }
        let source = platform.source.id
        try await runtime.start()
        func call(_ method: String) async throws -> JSONValue {
            try Task.checkCancellation()
            return try await runtime.invoke(source: source, capability: "auth@1", member: method, [.from(fields)], timeout: 12)
        }
        do {
            if platform.has("auth@1", "restoreSession") { _ = try await call("restoreSession") }
            var valid = false
            if platform.has("auth@1", "validate") {
                let v = try await call("validate")
                let state = v.string ?? v["status"]?.string
                if state == "invalid" { return "登录已失效，请重新登录" }
                valid = state == "valid"
            }
            if !valid, platform.has("auth@1", "getProfile") {
                let profile = try await call("getProfile")
                valid = profile["userId"]?.string?.isEmpty == false
            }
            guard valid else { return "已保存 · 登录状态未知" }
        } catch let error as PluginError where error.code == "auth-required" {
            return "登录已失效，请重新登录"
        }
        var member = MusicMembership.unknown
        if platform.has("auth@1", "getMembership"), let v = try? await call("getMembership") {
            member = MusicMembership(rawValue: v.string ?? v["name"]?.string ?? "") ?? (v["isMember"]?.bool == false ? .none : .unknown)
        }
        return "已登录 · " + member.rawValue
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
        // Intersect with installed permissions. Never let a remote signer
        // receive account headers, even if the plugin normally permits it.
        manifest.hosts = ["api.qishui.com", "beta-luna.douyin.com"].filter { platform.manifest.allows(host: $0) }
        manifest.permissions = manifest.permissions?.filter { $0 == "net" }
        try script.write(to: dir.appendingPathComponent(manifest.main))
        let runtime = PluginRuntime(manifest: manifest, directory: dir, dataDirectory: dir, legacyKeys: [], protocolClasses: [SodaRejectHTTP.self])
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
        } catch let error as PluginError where error.code == "signer" {
            throw MusicCoreError("汽水未返回完整音频，已禁用插件的第三方签名请求")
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

private final class SodaRejectHTTP: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url else { return true }
        return url.scheme?.lowercased() != "https" || (url.port ?? 443) != 443
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)) }
    override func stopLoading() {}
}
#endif
