# Coda MusicCore

为 iPhone 和 iPad 上的 [Coda](https://github.com/Wow-CaiCai/Coda) 增加本机多平台下载。MusicCore 在设备上运行 [MusicBot-Go](https://github.com/liuran001/MusicBot-Go) 的下载组件，通过 Coda 的「自定义源管理」配置。无需自建服务器、配置数据库或导入音源脚本。

**当前版本 0.3.18（48）** · iOS / iPadOS 16.0 及以上 · arm64 真机 · 未签名 IPA

## 模块化重构分支

本分支用于长期维护，基于 0.3.18 的应用代码。当前默认分支和已发布的 CI 包仍作为回退点。完整上游通过 [Git 子模块](.gitmodules) 固定，功能清单和接入补丁见 [开发说明](coda-native/ARCHITECTURE.md)。

## 安装与首次下载

1. 打开 [GitHub Actions 构建记录](https://github.com/SuancaiyuPro/Coda-Kugou-Source/actions/workflows/coda-native-source.yml)，进入最近一次成功的构建，下载 `Coda-MusicCore-Device`。解压后给 IPA 签名，再安装到设备。
2. 在 Coda 的 **设置 → 自定义源管理** 中启用 **MusicCore**，打开 **平台开关和扫码登录**，选择参与下载的平台。
3. 如需登录网易云、QQ 音乐或汽水音乐，先在 Coda 设置的插件页面安装并启用对应插件。应用已内置 [meizi 的插件源地址](https://github.com/meizijiu-18/coda-plugins)，无需手动填写。
4. 选择歌曲并打开「选择下载音源」。点 **自动选择最高音质** 可比较已启用平台的实际音质。想控制文件大小时，可以按指定音质查找，或直接选择某个平台和档位。

## 平台与登录

| 平台 | MusicCore 登录方式 |
| --- | --- |
| 酷狗音乐 | 用酷狗概念版扫码 |
| 网易云音乐 | 仅网页登录，需网易云插件 |
| QQ 音乐 | 使用 QQ 音乐插件提供的登录方式 |
| 汽水音乐 | 使用汽水音乐插件提供的登录方式 |
| 哔哩哔哩 | 用哔哩哔哩客户端扫码 |
| 酷我音乐 | 游客模式，当前下载器不使用登录账号 |

MusicCore 的登录凭据保存在本机钥匙串，独立于 Coda 主账号。打开 MusicCore 设置时，会检查已启用且已保存登录的平台，5 分钟内可复用检测结果。点 **检测** 可立即刷新。平台未返回会员信息时会显示「会员状态未知」，网络失败不会清除登录凭据。

从旧版升级后，如果网易云显示「重新登录后可检测」，请在 MusicCore 中重新网页登录一次。

## 音质与文件

- **音质以实际返回为准。** 平台标注的 Hi-Res 或无损档位可能返回较低码率的音频。可用音质取决于曲目、平台和账号权限，登录成功也不保证能下载无损版本。
- **文件名可自定义。** 在「下载文件」中设置模板，必须包含 `{歌名}`，还可使用 `{歌手}`、`{专辑}`、`{平台}` 和 `{音质}`。例如 `{歌手} - {歌名} [{平台} · {音质}]`。修改只影响新下载。
- **歌曲标签可开关。** 启用「自动写入歌曲标签」后，可为 MP3、FLAC 和 M4A 写入歌曲信息，以及可用的封面和歌词。

如果跨平台匹配失败，先核对歌手和曲目版本。汽水音乐搜索失败时，可从汽水歌曲页直接发起下载。若平台只返回试听片段，请检查账号权限或选择其他可用来源。

## 开发与构建

默认分支为 `ios-coda-native-custom-source`，重构分支为 `refactor/coda-modular`。本仓库维护对上游 Coda 的增量修改，构建时拉取固定版本的源码。

| 位置 | 用途 |
| --- | --- |
| [coda-native/swift/](coda-native/swift/) | 平台设置、账号、音质排序、下载和文件处理 |
| [coda-native/mobile/](coda-native/mobile/) | MusicBot-Go 移动端接口与测试 |
| [apply.py](coda-native/apply.py) | 将 MusicCore 接入 Coda 的自定义源和下载界面 |
| [build-core.sh](coda-native/build-core.sh) | 构建 MusicCore.xcframework 并运行 Go 测试 |
| [build-app.sh](coda-native/build-app.sh) | 运行 Swift 测试、编译应用并打包未签名 IPA |

[构建工作流](.github/workflows/coda-native-source.yml)使用 macOS 26 和 Go 1.26.x。向默认分支或重构分支推送 `coda-native/` 下的修改或更新工作流本身会触发构建。仅修改 README 不会重新打包。构建产物保留 14 天，`Coda-MusicCore-Checks` 包含测试记录和构建诊断信息。真实账号登录和下载仍需实机验证。

固定上游版本为 [Coda · 1e8deb6](https://github.com/Wow-CaiCai/Coda/commit/1e8deb626ff2b2d270bd967a2a9e1c8f674b8c4c) 和 [MusicBot-Go · 05df3b4](https://github.com/liuran001/MusicBot-Go/commit/05df3b4755595b52a07d4e4b4a99af12dae51718)。

## 旧版酷狗服务

<details>
<summary>仅供仍使用 bridge/ 和 JS 音源的用户展开查看。iOS 内置版可跳过。</summary>

以下是旧版服务的 [Northflank](https://northflank.com/) 部署示例，套餐和配额以控制台为准。

1. 创建项目后，添加一个 **PostgreSQL** Addon。保留数据库的私有网络，只让同项目的服务连接。
2. 通过 [GitHub 集成](https://northflank.com/docs/v1/application/getting-started/link-your-git-account) 授权仓库 `SuancaiyuPro/Coda-Kugou-Source`。创建 **Combined service**，使用根目录的 `Dockerfile` 构建 `bridge/` 服务。公开 **HTTP 8080**，健康检查可填 `/healthz`。
3. 在服务的运行时变量中配置下表的四项。`DATABASE_URL` 可在 Secret Group 中从 PostgreSQL Addon 继承，把 `POSTGRES_URI` 映射到这个名字。其他敏感值也存为运行时秘密。
4. 访问 Northflank 分配的 HTTPS 域名，以用户名 `admin` 和你设置的 `CODA_ADMIN_KEY` 登录。点「生成酷狗登录二维码」，用酷狗概念版扫码确认，再刷新管理页。
5. 在管理页点「下载 Coda 音源脚本」。把脚本保存到 iPhone 的「文件」，进入 **Coda → 设置 → 自定义源管理 → 本地导入**。启用 **Coda MusicBot 酷狗** 后，在「选择下载音源」里点名选它。

| 运行时变量 | 内容 |
| --- | --- |
| `DATABASE_URL` | PostgreSQL Addon 私有连接串 |
| `CODA_PUBLIC_ORIGIN` | 服务的 HTTPS 域名，包含 `https://`，省略末尾路径 |
| `CODA_ADMIN_KEY` | 管理员随机密钥，至少 24 字符 |
| `CODA_SOURCE_KEY` | 另一段独立随机密钥，至少 24 字符 |

PostgreSQL 保存经过 AES-GCM 加密的酷狗会话。请保留 `CODA_ADMIN_KEY`，它同时参与生成会话加密密钥。管理页生成的 JS 包含 `CODA_SOURCE_KEY`，只留在自己的设备上。轮换音源密钥后，需要重新下载并导入脚本。

本仓库的 `bridge/` 文件按 GPL-3.0-only 提供。

</details>
