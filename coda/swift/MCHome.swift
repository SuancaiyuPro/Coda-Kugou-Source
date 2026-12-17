// SPDX-License-Identifier: AGPL-3.0-only
#if os(iOS)
import SwiftUI

/// Search-only providers do not publish a personalized recommendation feed.
struct MCHome: View {
    @ObservedObject private var accounts = MCAccounts.shared
    @ObservedObject private var mode = AggregateMode.shared
    @Environment(\.openDestination) private var open
    @State private var login: MusicProvider?
    var showSearch = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showSearch {
                Button { open(.search("")) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                        Text("搜索歌曲或歌手")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote)
                    }
                    .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 15))
                }.buttonStyle(.plain)
            }
            HStack {
                Text("内置音乐平台").font(.headline)
                Spacer()
                Button { open(.sidebar(.settings)) } label: { Text("管理").font(.subheadline) }
            }
            VStack(spacing: 0) {
                ForEach(mode.order.compactMap { MCSite.site($0) }) { site in
                    HStack(spacing: 12) {
                        PlatformMark(provider: site.provider, size: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(site.name).font(.body.weight(.medium))
                            Text(mode.isUsingGuest(site.provider) ? accounts.subtitle(site) : "已关闭")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !mode.isUsingGuest(site.provider) {
                            Button("启用") { mode.toggleGuest(site.provider) }.buttonStyle(.bordered)
                        } else if accounts.saved.contains(site) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if site.supportsQR {
                            Button("扫码登录") { login = site.provider }
                                .font(.subheadline).buttonStyle(.bordered)
                        }
                    }.padding(.horizontal, 15).padding(.vertical, 11)
                }
            }.background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
            HStack {
                Button { open(.downloaded) } label: { Label("已下载", systemImage: "arrow.down.circle") }
                Spacer()
                Button { open(.downloadTasks) } label: { Label("下载任务", systemImage: "list.bullet") }
            }.font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, Theme.Layout.contentInset)
        .loginSheet(adding: $login)
    }
}
#endif
