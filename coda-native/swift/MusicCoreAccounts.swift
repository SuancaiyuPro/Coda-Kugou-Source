// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Security
import SwiftUI
import MusicCore

/// Credentials are separate from the Coda account manager.
@MainActor
final class MusicCoreAccounts: ObservableObject {
    static let shared = MusicCoreAccounts()

    @Published private(set) var saved = Set<MusicCoreSite>()
    @Published private(set) var failed = Set<MusicCoreSite>()
    @Published private(set) var enabled = MusicCoreSource.enabledSites()
    @Published private(set) var reports: [MusicCoreSite: String] = [:]
    private var checked: [MusicCoreSite: Date] = [:]
    private var restored = Set<MusicCoreSite>()
    private var versions: [MusicCoreSite: UInt64] = [:]

    private func key(_ site: MusicCoreSite) -> [String: Any] {
        let app = Bundle.main.bundleIdentifier ?? "Coda"
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: app + ".musiccore.source.v1",
                kSecAttrAccount as String: site.rawValue,
                kSecAttrSynchronizable as String: false]
    }

    private func restore(_ site: MusicCoreSite) {
        guard site.supportsLogin, !restored.contains(site) else { return }
        var query = key(site)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecInteractionNotAllowed { return }
        restored.insert(site)
        if result == errSecItemNotFound { return }
        guard result == errSecSuccess, let data = item as? Data,
              let raw = String(data: data, encoding: .utf8),
              ProbeRestoreAccount(site.rawValue, raw) else {
            failed.insert(site)
            return
        }
        saved.insert(site)
        changed(site)
    }

    func restoreAll() {
        MusicCoreSite.allCases.forEach(restore)
    }

    func requestVersion(_ site: MusicCoreSite) throws -> UInt64 {
        guard enabled.contains(site),
              CustomSourceStore.shared.enabledSources.contains(where: { $0.id == MusicCoreSource.id }) else {
            throw CancellationError()
        }
        restore(site)
        return versions[site, default: 0]
    }

    func setEnabled(_ value: Bool, site: MusicCoreSite) {
        guard value != enabled.contains(site) else { return }
        if value { enabled.insert(site) } else { enabled.remove(site) }
        UserDefaults.standard.set(enabled.map(\.rawValue).sorted(), forKey: MusicCoreSource.sitePreference)
        changed(site)
        CustomSourceStore.shared.refreshMusicCoreCapabilities()
        if value { Task { await check(site) } }
    }

    func sourceChanged() {
        for site in MusicCoreSite.allCases { changed(site) }
    }

    private func changed(_ site: MusicCoreSite) {
        versions[site, default: 0] &+= 1
        reports[site] = nil
        checked[site] = nil
        CustomSourceResults.shared.clear(sourceID: MusicCoreSource.id, platform: site.code)
        CustomSourceResults.downloads.clear(sourceID: MusicCoreSource.id, platform: site.code)
    }

    func save(_ site: MusicCoreSite, handle: String) throws {
        let raw = ProbeLoginSecret(handle, site.rawValue)
        guard !raw.isEmpty, raw.utf8.count <= 65_536 else {
            throw MusicCoreError("扫码未完成，请刷新二维码")
        }
        try persist(site, raw: raw)
    }

    func sodaFields(_ site: MusicCoreSite = .soda) throws -> [String: String] {
        var query = key(site)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let fields = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw MusicCoreError("网页仅提供试听，请在 MusicCore 中登录汽水音乐")
        }
        return fields
    }

    func saveQQ(_ confirmed: PlatformQRLogin.Confirmed, plugin: String) throws {
        var fields = confirmed.credentials.filter { ["uin", "qm_keyst", "qqmusic_key"].contains($0.key) }
        for pair in (confirmed.credentials["cookie"] ?? "").split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, ["uin", "qm_keyst", "qqmusic_key"].contains(parts[0]), fields[parts[0]] == nil {
                fields[parts[0]] = parts[1]
            }
        }
        guard let id = UInt64((fields["uin"] ?? "").drop(while: { $0 == "o" || $0 == "O" })), id > 0,
              let key = ["qqmusic_key", "qm_keyst"].first(where: { fields[$0]?.isEmpty == false }),
              let value = fields[key], value.utf8.count <= 8192,
              value.utf8.allSatisfy({ (33...126).contains($0) && ![34, 44, 59, 92].contains($0) }) else {
            throw MusicCoreError("QQ 音乐插件未返回有效账号和登录凭据，请更新插件")
        }
        let data = try JSONEncoder().encode(["uin": String(id), key: value, "plugin": plugin])
        try persist(.qqmusic, raw: String(decoding: data, as: UTF8.self))
    }

    func saveNetease(_ confirmed: PlatformQRLogin.Confirmed, plugin: String) throws {
        guard let token = confirmed.credentials["MUSIC_U"],
              !token.isEmpty, token.utf8.count <= 8192,
              token.utf8.allSatisfy({ (33...126).contains($0) && ![34, 44, 59, 92].contains($0) }) else {
            throw MusicCoreError("网易云插件未返回有效登录凭据，请检查插件版本")
        }
        let data = try JSONEncoder().encode(["music_u": token, "plugin": plugin])
        try persist(.netease, raw: String(decoding: data, as: UTF8.self))
    }

    func saveSoda(_ confirmed: PlatformQRLogin.Confirmed, plugin: String) throws {
        var fields = confirmed.credentials.filter { ["sessionid", "userid", "cookie"].contains($0.key) }
        fields["plugin"] = plugin
        guard let id = confirmed.credentials["sessionid"], (8...512).contains(id.utf8.count),
              id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || [45, 95, 46, 61].contains($0) }),
              fields["userid"]?.isEmpty == false,
              let raw = String(data: try JSONEncoder().encode(fields), encoding: .utf8), raw.utf8.count <= 65536 else {
            throw MusicCoreError("汽水插件未返回可用登录信息，请检查插件版本")
        }
        try persist(.soda, raw: raw)
    }

    private func persist(_ site: MusicCoreSite, raw: String) throws {
        let handle = ProbePrepareAccount(site.rawValue, raw)
        guard !handle.isEmpty else { throw MusicCoreError("新会话无法恢复，原登录状态未更改") }
        let query = key(site)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(raw.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        ProbeFinishAccount(handle, result == errSecSuccess)
        guard result == errSecSuccess else { throw MusicCoreError("本机钥匙串保存失败（\(result)）") }
        restored.insert(site)
        failed.remove(site)
        saved.insert(site)
        changed(site)
        Task { await check(site) }
    }

    func logout(_ site: MusicCoreSite) throws {
        let result = SecItemDelete(key(site) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw MusicCoreError("本机钥匙串无法移除此账号（\(result)）")
        }
        ProbeLogout(site.rawValue)
        restored.insert(site)
        failed.remove(site)
        saved.remove(site)
        changed(site)
    }

    private struct Report: Decodable, Sendable { let State, Member: String }

    func check(_ site: MusicCoreSite, force: Bool = false) async {
        guard saved.contains(site), enabled.contains(site), reports[site] != "检测中…",
              force || Date().timeIntervalSince(checked[site] ?? .distantPast) > 300 else { return }
        let version = versions[site]
        reports[site] = "检测中…"
        var result = "检测失败 · 登录状态未知"
        do {
            let fields = try sodaFields(site)
            if site.supportsQR {
                let raw = String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
                let name = site.rawValue
                let reply: Report = try await MusicCoreSource.read { ProbeCheckSession(name, raw) }
                if reply.State == "valid" { result = "已登录 · " + (reply.Member.isEmpty ? "会员状态未知" : reply.Member) }
                if reply.State == "invalid" { result = "登录已失效，请重新登录" }
            } else {
                result = try await MusicCoreSoda.check(site, fields)
            }
        } catch {}
        guard versions[site] == version else { return }
        if Task.isCancelled { reports[site] = nil; return }
        reports[site] = result
        checked[site] = Date()
    }

    func status(_ site: MusicCoreSite) -> String {
        if failed.contains(site) { return "请重新登录" }
        if saved.contains(site) { return reports[site] ?? "已保存 · 未检测" }
        return (site.supportsLogin) ? "未登录" : "游客模式"
    }
}

@MainActor
final class MusicCoreQRLogin: ObservableObject {
    private struct Challenge: Decodable, Sendable { let State, Handle, Image, Text: String }

    let site: MusicCoreSite
    @Published private(set) var status = "正在获取二维码…"
    @Published private(set) var image: UIImage?
    private(set) var handle: String?

    init(_ site: MusicCoreSite) { self.site = site }

    func run() async throws {
        let name = site.rawValue
        let code: Challenge = try await MusicCoreSource.read { ProbeLoginOpen(name) }
        defer { if !code.Handle.isEmpty { ProbeLoginClose(code.Handle) }; handle = nil }
        try Task.checkCancellation()
        guard code.State == "pending", !code.Handle.isEmpty else {
            throw MusicCoreError(status: code.State)
        }
        handle = code.Handle
        if let data = Data(base64Encoded: code.Image, options: .ignoreUnknownCharacters) {
            image = UIImage(data: data)
        }
        if image == nil && !code.Text.isEmpty { image = PlatformQRLogin.qrImage(code.Text) }
        guard image != nil else { throw MusicCoreError("无法显示平台二维码") }

        while !Task.isCancelled {
            switch ProbeLoginState(code.Handle) {
            case "pending": status = "等待扫码"
            case "scanned": status = "已扫码，请在\(site.loginApp)中确认"
            case "success":
                try Task.checkCancellation()
                try MusicCoreAccounts.shared.save(site, handle: code.Handle)
                return
            case "expired", "timeout": throw MusicCoreError("二维码已过期，请刷新")
            default: throw MusicCoreError("平台未完成登录，请刷新二维码")
            }
            try await Task.sleep(nanoseconds: 900_000_000)
        }
        throw CancellationError()
    }

    func cancel() {
        if let handle { ProbeLoginClose(handle) }
        handle = nil
    }

    func show(_ error: Error) {
        image = nil
        status = error.localizedDescription
    }
}

@MainActor
final class MusicCoreSettingsSession: ObservableObject {
    let pluginSession = PlatformLoginSession()
    @Published private(set) var pluginLogin: PlatformQRLogin?

    private(set) var pluginTitle = ""

    func beginPlugin(_ site: MusicCoreSite) throws {
        stop()
        guard site == .netease || site == .soda || site == .qqmusic else { throw CancellationError() }
        let provider: MusicProvider = site == .netease ? .netease : (site == .qqmusic ? .qq : .qishui)
        guard provider.isAvailable else {
            throw MusicCoreError("请先在 Coda 设置的插件页面安装并启用" + site.name + "插件")
        }
        let plugin = try MusicCoreSoda.loginIdentity(provider)
        pluginSession.select(provider)
        let page = pluginSession.login(for: provider)
        guard page is ScriptQRLogin else {
            pluginSession.end()
            throw MusicCoreError("当前插件没有提供登录方式，请更新插件")
        }
        if site == .netease {
            guard page.methods.contains(.web) else {
                pluginSession.end()
                throw MusicCoreError("当前网易云插件不支持网页登录，请更新插件")
            }
            page.method = .web
        }
        pluginSession.musicCoreSave = { actual, confirmed in
            guard actual == provider, try MusicCoreSoda.loginIdentity(provider) == plugin else { throw CancellationError() }
            if site == .netease {
                try MusicCoreAccounts.shared.saveNetease(confirmed, plugin: plugin)
            } else if site == .qqmusic {
                try MusicCoreAccounts.shared.saveQQ(confirmed, plugin: plugin)
            } else {
                try MusicCoreAccounts.shared.saveSoda(confirmed, plugin: plugin)
            }
        }
        pluginTitle = site.name
        pluginLogin = page
    }

    @Published private(set) var login: MusicCoreQRLogin?
    @Published private(set) var running = false
    private var task: Task<Void, Never>?

    func begin(_ site: MusicCoreSite) {
        stop()
        guard site.supportsQR else { return }
        let attempt = MusicCoreQRLogin(site)
        login = attempt
        running = true
        task = Task { [weak self] in
            do {
                try await attempt.run()
                guard let self, self.login === attempt else { return }
                self.login = nil
            } catch is CancellationError {
            } catch {
                guard let self, self.login === attempt else { return }
                attempt.show(error)
            }
            if let self, self.login == nil || self.login === attempt {
                self.running = false
            }
        }
    }

    func stop() {
        if pluginLogin != nil {
            pluginSession.end()
            pluginSession.musicCoreSave = nil
            pluginLogin = nil
        }
        task?.cancel()
        task = nil
        login?.cancel()
        login = nil
        running = false
    }
}

struct MusicCoreSettings: View {
    @AppStorage(MusicCoreNaming.key) private var pattern = MusicCoreNaming.standard
    @AppStorage("musiccore.embedTags") private var embedTags = true
    @ObservedObject var session: MusicCoreSettingsSession
    @ObservedObject private var accounts = MusicCoreAccounts.shared
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let page = session.pluginLogin {
                    ScrollView {
                        PlatformLoginSheet(addsAccount: false, session: session.pluginSession, login: page, webOnly: session.pluginSession.selection == .netease)
                            .padding(.vertical)
                    }
                    .onReceive(session.pluginSession.$isFinished) { finished in
                        if finished {
                            Task { @MainActor in
                                if session.pluginLogin === page { session.stop() }
                            }
                        }
                    }
                } else if let login = session.login {
                    MusicCoreQRView(login: login, running: session.running) { session.begin(login.site) }
                } else {
                    Form {
                        Section {
                            Toggle("自动写入歌曲标签", isOn: $embedTags)
                            TextField("文件名模板", text: $pattern)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Text(MusicCoreNaming.name(pattern, title: "Type 1", artist: "Astrix", album: "Type 1",
                                                      platform: "酷狗音乐", quality: "无损") + ".flac")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("恢复默认命名") { pattern = MusicCoreNaming.standard }
                        } header: {
                            Text("下载文件")
                        } footer: {
                            Text("模板需含 {歌名}，可用 {歌手}、{专辑}、{平台}、{音质}。仅影响新下载。MP3、FLAC、M4A 可写入歌曲信息及可用的封面和歌词。")
                        }
                        Section {
                            ForEach(MusicCoreSite.allCases) { site in platform(site) }
                        } footer: {
                            Text("平台开关只用于 MusicCore 匹配音频。QQ 音乐、汽水登录和网易云网页登录由已安装的对应插件提供，不会切换 Coda 主账号。MusicCore 登录凭证仅保存在本机钥匙串。")
                        }
                    }
                }
            }
            .navigationTitle(session.pluginLogin != nil ? session.pluginTitle : (session.login?.site.loginApp ?? "MusicCore"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if session.login != nil || session.pluginLogin != nil {
                        Button("返回") { session.stop() }
                    } else {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .alert("账号操作失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .task {
                accounts.restoreAll()
                for site in MusicCoreSite.allCases where !Task.isCancelled { await accounts.check(site) }
            }
        }
    }

    private func platform(_ site: MusicCoreSite) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { accounts.enabled.contains(site) },
                                 set: { accounts.setEnabled($0, site: site) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(site.name)
                    Text(accounts.status(site)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if site.supportsLogin {
                HStack(spacing: 16) {
                    if site == .soda || site == .qqmusic {
                        Button(accounts.saved.contains(site) ? "重新登录" : "登录" + site.name) {
                            do { try session.beginPlugin(site) } catch { self.error = error.localizedDescription }
                        }
                    } else if site.supportsQR {
                        Button(accounts.saved.contains(site) ? "重新扫码" : "扫码登录") { session.begin(site) }
                    }
                    if site == .netease {
                        Button(accounts.saved.contains(site) ? "重新网页登录" : "网页登录") {
                            do { try session.beginPlugin(site) } catch { self.error = error.localizedDescription }
                        }
                    }
                    if accounts.saved.contains(site), accounts.enabled.contains(site) {
                        Button("检测") { Task { await accounts.check(site, force: true) } }
                            .disabled(accounts.reports[site] == "检测中…")
                    }
                    if accounts.saved.contains(site) || accounts.failed.contains(site) {
                        Button("退出本机", role: .destructive) {
                            do { try accounts.logout(site) } catch { self.error = error.localizedDescription }
                        }
                    }
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
    }
}

private struct MusicCoreQRView: View {
    @ObservedObject var login: MusicCoreQRLogin
    let running: Bool
    let refresh: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("用\(login.site.loginApp)扫一扫").font(.headline)
                if running || login.image != nil {
                    LoginQRCodeFrame(image: login.image) { EmptyView() }
                        .accessibilityLabel("登录二维码")
                }
                Text(login.status).font(.subheadline).foregroundStyle(.secondary)
                Text("可用另一台设备扫码。若官方 App 支持识别相册，也可在本机截图后识别。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("刷新二维码", action: refresh).buttonStyle(.bordered)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .qrLoginLifecycle(isPending: running) {}
    }
}
#endif
