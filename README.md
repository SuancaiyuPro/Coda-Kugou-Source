# Coda MusicBot 酷狗音源

把 MusicBot-Go 的酷狗概念版扫码会话接到 Coda 的洛雪格式音源接口。Coda 把曲目哈希、时长和音质发给自己的服务，服务核对酷狗返回的音频地址，再由 Coda 向音频服务器下载。服务只读取音频开头做格式检查，音乐文件不经过服务转发。

首版只接酷狗。它会尝试用户账号已获准播放的 MP3 或 FLAC，并在目标音质不可用时尝试较低档位。遇到试听、时长不符、加密格式或设备验证时会返回失败。首次扫码和登录失效后的重新扫码都在服务管理页完成，不需要 Telegram 账号或 Bot Token。

## Northflank 免费部署

选择 **Developer Sandbox**，保留免费计划和单实例。在 [Northflank](https://northflank.com/) 中完成以下配置。

1. 创建项目后，添加一个 **PostgreSQL** Addon。保留数据库的私有网络，只让同项目的服务连接。
2. 通过 [GitHub 集成](https://northflank.com/docs/v1/application/getting-started/link-your-git-account) 授权仓库 `SuancaiyuPro/Coda-Kugou-Source`。创建 **Combined service**，选择仓库默认分支和根目录的 Dockerfile。公开 **HTTP 8080**，健康检查可填 `/healthz`。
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

Northflank 免费档的注册条件和配额以实际控制台为准。部署、扫码和《你就不要想起我（DJ79 Remix）》的整曲下载需要真人账号和真机验证。

## 上游

复用 [liuran001/MusicBot-Go](https://github.com/liuran001/MusicBot-Go) 的酷狗代码，构建固定到提交 `05df3b4755595b52a07d4e4b4a99af12dae51718`。本仓库的 `bridge/` 文件按 GPL-3.0-only 提供。
