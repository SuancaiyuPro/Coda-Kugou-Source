// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import Foundation
import SwiftUI
import Security
import MusicCore

// Native sessions never enter the JS runtime, account export or Coda sync.
@MainActor
final class MCAccounts: ObservableObject {
    static let shared = MCAccounts()
    @Published private(set) var saved = Set<MCSite>()
    @Published private(set) var failed = Set<MCSite>()

    private func query(_ site: MCSite) -> [String: Any] {
        let bundle = Bundle.main.bundleIdentifier ?? "CodaMC"
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: bundle + ".local.musiccore.v1",
                kSecAttrAccount as String: site.rawValue,
                kSecAttrSynchronizable as String: false]
    }

    func restore() {
        for site in MCSite.allCases where site.supportsQR && !saved.contains(site) {
            var q = query(site)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var object: CFTypeRef?
            let result = SecItemCopyMatching(q as CFDictionary, &object)
            if result == errSecItemNotFound { continue }
            guard result == errSecSuccess, let data = object as? Data,
                  let raw = String(data: data, encoding: .utf8),
                  ProbeRestoreAccount(site.rawValue, raw) else { failed.insert(site); continue }
            saved.insert(site)
            failed.remove(site)
        }
    }

    func commit(_ site: MCSite, handle: String) throws {
        let raw = ProbeLoginSecret(handle, site.rawValue)
        guard !handle.isEmpty,
              !raw.isEmpty, raw.utf8.count <= 65536 else { throw MCError("扫码未完成，请刷新二维码") }
        let q = query(site)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(raw.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw MCError("无法写入本机钥匙串，请检查签名后重新扫码（\(status)）")
        }
        guard ProbeRestoreAccount(site.rawValue, raw) else {
            try logout(site)
            throw MCError("平台未提供可恢复的会话，请重新登录")
        }
        failed.remove(site)
        saved.insert(site)
        if !AggregateMode.shared.isUsingGuest(site.provider) { AggregateMode.shared.toggleGuest(site.provider) }
    }

    func logout(_ site: MCSite) throws {
        let status = SecItemDelete(query(site) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MCError("本机钥匙串无法移除此账号（\(status)）")
        }
        ProbeLogout(site.rawValue)
        saved.remove(site)
        failed.remove(site)
    }

    func subtitle(_ site: MCSite) -> String {
        if failed.contains(site) { return "登录信息读取失败 · 请重新登录" }
        if saved.contains(site) { return "已保存登录 · 仅本机" }
        return site.supportsQR ? "未登录 · 支持扫码" : "游客模式"
    }
}

// Reuse Coda's presentation owner across app switches. Only the short-lived
// opaque handle is held here. A confirmed code never contains a JS credential.
@MainActor
final class MCLogin: PlatformQRLogin {
    private struct Challenge: Decodable {
        let State, Handle, Image, Text: String
    }
    let site: MCSite
    private var handle: String?
    init(_ site: MCSite) { self.site = site; super.init() }
    override var prompt: String { "请用\(site.scanApp)扫码登录" }
    override var singleDeviceHint: String? {
        "可在另一台设备上扫码。若平台支持相册识别，也可截图后在官方 App 内扫一扫。登录信息仅存于本机钥匙串。"
    }
    override var hasPendingCode: Bool { handle != nil }
    override func discardPendingCode() {
        if let handle { ProbeLoginClose(handle) }
        handle = nil
        image = nil
    }
    override func cancel() { discardPendingCode() }

    override func run() async throws -> Confirmed? {
        if handle == nil {
            beginNewCode()
            let key = site.rawValue
            let item = try await MCBridge.read(Challenge.self) { ProbeLoginOpen(key) }
            if Task.isCancelled {
                ProbeLoginClose(item.Handle)
                throw CancellationError()
            }
            guard item.State == "pending", !item.Handle.isEmpty else {
                status = MCError.describe(item.State)
                return nil
            }
            handle = item.Handle
            if let data = Data(base64Encoded: item.Image, options: .ignoreUnknownCharacters) {
                image = UIImage(data: data)
            }
            if image == nil && !item.Text.isEmpty { image = Self.qrImage(item.Text) }
            guard image != nil else {
                discardPendingCode()
                status = "二维码生成失败，请刷新"
                return nil
            }
        }
        guard let h = handle else { return nil }
        while handle == h {
            try Task.checkCancellation()
            let state = ProbeLoginState(h)
            switch state {
            case "pending": status = "等待扫码"
            case "scanned": status = "已扫码，请在\(site.scanApp)中确认"
            case "success":
                status = "正在保存到本机"
                return Confirmed(credentials: [:], nickname: site.short)
            default:
                discardPendingCode()
                status = state == "expired" || state == "timeout" ? "二维码已过期，请刷新" : MCError.describe(state)
                return nil
            }
            try await Task.sleep(nanoseconds: 900_000_000)
        }
        throw CancellationError()
    }

    func commit() throws {
        try Task.checkCancellation()
        guard let handle else { throw CancellationError() }
        defer { discardPendingCode() }
        try MCAccounts.shared.commit(site, handle: handle)
    }
}
#endif
