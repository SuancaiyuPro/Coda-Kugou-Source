#!/usr/bin/env python3
"""Apply the iOS overlay to the exact Coda revision. Fail on upstream drift."""
import pathlib
import shutil
import sys

here = pathlib.Path(__file__).resolve().parent
root = pathlib.Path(sys.argv[1]).resolve()
src = root / 'Sources/Coda'

def edit(path, before, after, count=1):
    file = src / path
    text = file.read_text()
    if text.count(before) != count:
        raise ValueError(f"unexpected Coda source in {file.name}: {before[:72]}")
    file.write_text(text.replace(before, after))

for swift in (here/'swift').glob('*.swift'):
    shutil.copyfile(swift, src/'Core'/swift.name)

edit(root/'Package.swift', '    targets: [\n        .target(\n            name: "CodaCore",\n            dependencies: [', '''    targets: [
        .binaryTarget(name: "MusicCore", path: "MusicCore.xcframework"),
        .target(
            name: "CodaCore",
            dependencies: [
                .target(name: "MusicCore", condition: .when(platforms: [.iOS])),''')

edit('Core/Plugins/PluginManager.swift', '            PluginInterface.shared.install()', '''            PluginInterface.shared.install()
            #if os(iOS)
            MCPlatform.install()
            #endif''')
edit('Features/Shared/PlatformLoginSession.swift','            if addsAccount {','''            #if os(iOS)
            if let native = login as? MCLogin {
                try native.commit()
                ToastCenter.shared.show("\\(native.site.name)已登录，凭证仅存本机")
                isFinished = true
                return
            }
            #endif
            if addsAccount {''')
account='Features/Pages/MusicAccountsSection.swift'
edit(account, '    @ObservedObject private var aggregate = AggregateMode.shared','''    @ObservedObject private var aggregate = AggregateMode.shared
    #if os(iOS)
    @ObservedObject private var coreAccounts = MCAccounts.shared
    #endif''')
edit(account,'                    presentation.addingProvider = aggregate.order.first { !signedIn.contains($0) } ?? aggregate.order.first ?? .netease','''                    #if os(iOS)
                    let choices = aggregate.order.filter(MCSite.loginCapable)
                    presentation.addingProvider = choices.first { provider in
                        if let site = MCSite.site(provider) { return !coreAccounts.saved.contains(site) }
                        return !signedIn.contains(provider)
                    } ?? choices.first
                    #else
                    presentation.addingProvider = aggregate.order.first { !signedIn.contains($0) } ?? aggregate.order.first ?? .netease
                    #endif''')
context = r'                Button("登录\(provider.name)", systemImage: "person.badge.plus") { presentation.addingProvider = provider }'
edit(account,context,r'''                #if os(iOS)
                if MCSite.loginCapable(provider) {
                    Button("登录\(provider.name)", systemImage: "person.badge.plus") { presentation.addingProvider = provider }
                }
                if let site = MCSite.site(provider), coreAccounts.saved.contains(site) || coreAccounts.failed.contains(site) {
                    Button(role: .destructive) {
                        do { try coreAccounts.logout(site) } catch { presentation.errorMessage = error.localizedDescription }
                    } label: { Label("退出本机登录", systemImage: "rectangle.portrait.and.arrow.right") }
                }
                #else
''' + context + '''
                #endif''')
edit(account,'    private var provider: MusicProvider { session.selection ?? initialProvider }','''    private var loginProviders: [MusicProvider] {
        #if os(iOS)
        return MusicProvider.allCases.filter(MCSite.loginCapable)
        #else
        return MusicProvider.allCases
        #endif
    }
    private var provider: MusicProvider {
        let selected = session.selection ?? initialProvider
        return loginProviders.contains(selected) ? selected : (loginProviders.first ?? initialProvider)
    }''')
edit(account,'        if MusicProvider.allCases.isEmpty {','        if loginProviders.isEmpty {')
edit(account,'            ForEach(MusicProvider.allCases) { item in','            ForEach(loginProviders) { item in')
edit(account,'            if isReordering { Text("拖动调整平台顺序，同一平台的账号一起移动。") }','''            if isReordering { Text("拖动调整平台顺序，同一平台的账号一起移动。") }
            #if os(iOS)
            else { Text("MC 为内置音源。轻点切换启用状态，长按可扫码或退出。登录仅用于本机搜索、播放和下载，不参与导出或同步。") }
            #endif'''.replace('else { Text("MC','if !isReordering { Text("MC'))
edit('Features/Shared/AccountSwitcherCard.swift','    let identity: AccountCardIdentity','''    let identity: AccountCardIdentity
    #if os(iOS)
    @ObservedObject private var mcAccounts = MCAccounts.shared
    #endif''')
edit('Features/Shared/AccountSwitcherCard.swift','        if identity.isGuest { return String(localized: "未登录") }','''        #if os(iOS)
        if let site = MCSite.site(identity.provider) { return mcAccounts.subtitle(site) }
        #endif
        if identity.isGuest { return String(localized: "未登录") }''')
edit('Features/Pages/OnboardingView.swift','登录音乐平台账号，集中管理各平台的歌单与收藏，获取每日推荐和个性化歌单。之后可在设置中添加更多账号并随时切换。','内置六个音乐平台，可直接搜索歌曲。酷狗概念版、网易云音乐和哔哩哔哩支持扫码。可稍后在设置中登录。')

if (here/'downloads.py').exists():
    exec((here/'downloads.py').read_text(), globals())


# Keep plugin home feeds intact. Avoid a perpetual row of empty placeholders
# when only the six search providers are present.
home='Features/Home/AggregateHomeView.swift'
edit(home,'                    if mode.browsingProviders.isEmpty {','''                    if onlyLocalAudio {
                        #if os(iOS)
                        MCHome().pageSection(kind: "mc-home", estimatedHeight: 560)
                        #endif
                    } else if mode.browsingProviders.isEmpty {''')
edit(home,'    private var emptyPage: some View {','''    private var onlyLocalAudio: Bool {
        #if os(iOS)
        return mode.order.contains { MCSite.site($0) != nil } && mode.browsingProviders.allSatisfy { MCSite.site($0) != nil }
        #else
        return false
        #endif
    }

    private var emptyPage: some View {''')
search='Features/Pages/SearchView.swift'
edit(search, '                    ExploreShelves()', '''                    #if os(iOS)
                    if !mode.order.isEmpty && mode.order.allSatisfy({ MCSite.site($0) != nil }) {
                        MCHome(showSearch: false)
                    } else {
                        ExploreShelves()
                    }
                    #else
                    ExploreShelves()
                    #endif''')
edit(search,'    private var scopePicker: some View {\n        Picker("", selection: $session.scope) {','''    @ViewBuilder private var scopePicker: some View {
        if mode.searchProviders.count > 4 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    scopeButton(.all)
                    ForEach(mode.searchProviders) { item in scopeButton(.platform(item)) }
                }.padding(.horizontal, Theme.Layout.contentInset)
            }
        } else { compactPicker }
    }

    private func scopeButton(_ target: SearchSession.Scope) -> some View {
        let chosen = session.scope == target
        return Button { session.scope = target } label: {
            Text(target.title).font(.subheadline.weight(.medium))
                .foregroundStyle(chosen ? Color.white : Color.primary)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(chosen ? Theme.accent : Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var compactPicker: some View {
        Picker("", selection: $session.scope) {''')
print('Applied Coda MusicCore iOS overlay.')
