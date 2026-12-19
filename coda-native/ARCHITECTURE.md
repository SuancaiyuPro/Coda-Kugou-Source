# Coda 扩展开发

本分支将上游工程、功能实现和上游接入点分别维护。模块指源码和补丁的组织方式，最终仍编译为一个应用。各组存在编译依赖，不能随意关闭单组。

## 生成工作副本

从仓库根目录执行以下操作。首次克隆可加 `--recurse-submodules`。使用新的临时目录可以保留本地的上游改动。

```bash
git submodule update --init upstream/Coda
work="$(mktemp -d)"
git clone --local --no-checkout upstream/Coda "$work/Coda"
git -C "$work/Coda" checkout --detach "$(git rev-parse HEAD:upstream/Coda)"
python3 coda-native/apply.py "$work/Coda" --check
python3 coda-native/apply.py "$work/Coda"
git -C "$work/Coda" diff --check
```

工作副本用于阅读和验证接入点。完整编译还需 MusicCore.xcframework，参见仓库的 iOS 构建工作流。工作流在干净副本里应用补丁，不向上游推送任何修改。

## 维护边界

| 清单项 | 负责内容 |
| --- | --- |
| integration | Swift 包依赖、自定义源注册与设置入口 |
| playback | 播放请求、结果缓存与播放音源选择 |
| downloads | 下载队列、音质选择、校验、标签和离线存储 |
| accounts | 登录窗口、账号隔离及汽水插件会话 |
| plugin-index | 内置插件源的导入和恢复 |

现有 Swift 文件保留在 swift 目录，Go 端和平台适配器仍在 mobile 与 kugou。每个新功能应在 modules.json 注册自己的补丁和 Swift 源文件。默认目标为 Coda 的自定义源目录，未来新增界面等功能可在清单项中指定相对上游根目录的 destination，确保目标在相应编译范围内。

修改既有接入点时只重新导出该功能负责的文件。在已应用补丁的工作副本中用 git diff -- 指定该组所有路径，保存到对应的 patches 文件。不要把其他组的改动一并导出。Swift 新文件直接维护在本仓库。每次验证都从干净副本开始。

## 升级与回退

升级上游时同步更新子模块提交、工作流 CODA_REV、README 版本引用。先检查补丁能否完整应用，再运行 iOS 编译及回归测试。CI 用分支名区分并发任务。遇到冲突时按 Git 报告的文件和行号修正，禁止忽略失败继续打包。

迁移基线是 v0.3.18-ci。合并前重点验证升级安装、已有登录、下载队列、离线文件和源选择。主分支的发行流程保持独立。
