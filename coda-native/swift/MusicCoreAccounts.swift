// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Security
import SwiftUI
import MusicCore

/// Sign-ins used by the custom source. The Coda account manager and scripts
/// cannot read these credentials.
@MainActor
final class MusicCoreAccounts: ObservableObject {
    static let shared = MusicCoreAccounts()

    @Published private(set) var saved = Set<MusicCoreSite>()
    @Published private(set) var failed = Set<MusicCoreSite>()
    @Published private(set) var enabled = MusicCoreSource.enabledSites()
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
        guard site.supportsQR, !restored.contains(site) else { return }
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
    }

    func sourceChanged() {
        for site in MusicCoreSite.allCases { changed(site) }
    }

    private func changed(_ site: MusicCoreSite) {
        versions[site, default: 0] &+= 1
        CustomSourceResults.shared.clear(sourceID: MusicCoreSource.id, platform: site.code)
    }

    func save(_ site: MusicCoreSite, handle: String) throws {
        let raw = ProbeLoginSecret(handle, site.rawValue)
        guard !raw.isEmpty, raw.utf8.count <= 65_536 else {
            throw MusicCoreError("扫码未完成，请刷新二维码")
        }
        let query = key(site)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(raw.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw MusicCoreError("本机钥匙串保存失败（\(result)）") }
        guard ProbeRestoreAccount(site.rawValue, raw) else {
            try logout(site)
            throw MusicCoreError("平台会话无法恢复，请重新扫码")
        }
        restored.insert(site)
        failed.remove(site)
        saved.insert(site)
        changed(site)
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

    func status(_ site: MusicCoreSite) -> String {
        if failed.contains(site) { return "请重新扫码" }
        if saved.contains(site) { return "已保存登录" }
        return site.supportsQR ? "未登录" : "游客模式"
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
    @Published private(set) var login: MusicCoreQRLogin?
    @Published private(set) var running = false
    private var task: Task<Void, Never>?

    func begin(_ site: MusicCoreSite) {
        stop()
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
        task?.cancel()
        task = nil
        login?.cancel()
        login = nil
        running = false
    }
}

struct MusicCoreSettings: View {
    @ObservedObject var session: MusicCoreSettingsSession
    @ObservedObject private var accounts = MusicCoreAccounts.shared
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let login = session.login {
                    MusicCoreQRView(login: login, running: session.running) { session.begin(login.site) }
                } else {
                    Form {
                        Section {
                            ForEach(MusicCoreSite.allCases) { site in platform(site) }
                        } footer: {
                            Text("平台开关只用于 MusicCore 匹配音频。扫码确认后，凭证仅保存在本机钥匙串。")
                        }
                    }
                }
            }
            .navigationTitle(session.login?.site.loginApp ?? "MusicCore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if session.login != nil {
                        Button("返回") { session.stop() }
                    } else {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .alert("账号操作失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .task { accounts.restoreAll() }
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
            if site.supportsQR {
                HStack(spacing: 16) {
                    Button(accounts.saved.contains(site) ? "重新扫码" : "扫码登录") { session.begin(site) }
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
