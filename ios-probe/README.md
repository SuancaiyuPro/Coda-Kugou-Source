# MusicCore 0.1.0 · iOS 原生库验证

此独立应用不改动 Coda。目标为 iOS 16 及以上的 arm64 iPhone，模拟器切片适用于 Apple 芯片。使用自己的签名安装未签名 IPA，默认标识为 app.suancaiyupro.musiccore.probe。

1. 首次打开可断网。应显示 6 / 6、ios 和 arm64。再点击「重新自检」确认第二次也通过。
2. 需要检查真实请求时，选择平台，输入公开歌曲名，点「搜索前 5 条」。只有这一步会主动查询对应平台的公开曲目。换平台后再点一次搜索。无需提交登录凭证。
3. 可用「分享测试报告」检查各平台最近一次结果。报告不含关键词、曲目或设备标识。若启动即退出，请保留系统崩溃报告。

自检验证 Swift 和 Go 双向字符串传递，六个真实适配器依次识别样例链接、拒绝无效链接。它不检验下载、会员权限、音质和后台播放。服务端拒绝或搜索失败与离线桥接失败分开记录。没有为 iOS 启用完整机器人或本地 HTTP 服务。

## 编译

在装有 Xcode 和 Go 1.26.7 或以上版本的 Apple 芯片 Mac 上，从此目录执行 `bash build.sh`。脚本从上游获取指定版本，不读取账号或签名材料。输出在 out 目录。模拟器执行独立 Swift 校验程序，不接触真机。

使用 Swift 时链接 MusicCore.xcframework，添加 Security 和 SystemConfiguration 系统框架。Bridge.swift 是调用示例。不要在 UI 线程运行同步搜索。

## 来源

- [MusicBot-Go](https://github.com/liuran001/MusicBot-Go/tree/05df3b4755595b52a07d4e4b4a99af12dae51718) 的公开平台适配器，按上游 GPL-3.0 使用，保留依赖各自的许可。新增验证代码按 GPL-3.0-only 提供。
- [Go Mobile](https://github.com/golang/mobile/tree/8278c22f72ca5265d495839eebb0f0512978cd6e) 生成 Objective-C 接口，由 Swift 导入。
