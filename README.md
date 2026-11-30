# WallpaperMobile for iOS / iPadOS

在 iPhone 与 iPad 上浏览、下载并播放 Steam 创意工坊里的 Wallpaper Engine 壁纸。
这是 Android 版 [WallpaperMobile 0.5.22](https://github.com/XiongFangzhou/WallpaperMobile) 的原生 Swift 移植。

> **状态**：P1 已完成并**通过 CI 编译与单元测试**（Xcode 26.3 / iOS 17+，41 个测试全绿）。
> 包含 Steam 连接、创意工坊浏览/详情/评论、断点续传下载、本地库、播放器、效果设置、
> 导出为视频/实况照片，以及 iPad 两栏布局与「壁纸展示模式」。
> 场景（Scene）渲染为 P2，见 [Roadmap](Docs/04-roadmap.md)。

## 下载可安装的 IPA

每次推送到 `main` 都会自动构建，产物在 **[Releases › latest](https://github.com/yuanzhi9527/WallpaperMobile-iOS/releases/tag/latest)**：

- `WallpaperMobile-unsigned.ipa` — 未签名包，用 Sideloadly 以你的 Apple ID 签名后装到 iPad
- `WallpaperMobile-unsigned.ipa.sha256` — 校验值

一步步的安装说明（含 Windows 侧签名、7 天续签、iPad 验收清单）见
[完整操作手册](Docs/08-walkthrough.md)；想直接取包可以运行：

```bash
python3 Tools/probe/fetch_ipa.py      # 下载 + 打印 bundle id / 版本 / 架构 / 签名状态
```

## 为什么需要重写而不是「打包 APK」

APK 是 Android 的 Dalvik 字节码 + Android 框架依赖（`WallpaperManager`、`WallpaperService`、
`MediaCodec`、`android.graphics`），iOS 没有任何一层能执行它。可行路径只有一条：**用仓库里
MIT 许可的 Java 源码做原生重写**。哪些逻辑能 1:1 照搬、哪些必须换实现，写在
[移植报告](Docs/01-port-report.md)。

最关键的三点：

| Android | iOS | 处理 |
| --- | --- | --- |
| `WallpaperManager` 设置动态壁纸 | 无公开 API | 导出为视频/实况照片 + 应用内「壁纸展示模式」 |
| JavaSteam（Steam CM 协议） | 无 Swift 实现 | 用 Swift 重写最小 CM 客户端（WebSocket + protobuf + 统一消息 + CDN） |
| `WallpaperService` 常驻渲染 | 不允许 | 前台播放 + 导出的成片 |

## 功能对照

| 功能 | Android | iOS（本工程） |
| --- | --- | --- |
| 工坊搜索 / 排序 / 筛选 / 分页 | ✅ | ✅（同 appid、同标签体系、同排序映射） |
| 公开浏览（免登录） | ✅ | ✅（匿名 CM 会话） |
| 账号登录 + Steam Guard | ✅ | ✅（密码登录 + 验证码 + 设备确认轮询） |
| 作品详情 / 评分 / 好评差评 | ✅ | ✅ |
| 评论列表 | ✅ | ✅（Steam 客户端统一消息） |
| 收藏 | ✅ | ✅ |
| 断点续传下载（chunk 级 Adler-32） | ✅ | ✅（同算法、同校验门槛） |
| 在线播放 | ✅ | ✅（AVPlayer + Range） |
| 本地播放器（倍速/手势/续播） | ✅ | ✅ |
| 效果设置（色彩/运动/构图） | ✅ | ✅（同一份 `EffectOptions`） |
| 设为动态壁纸 | ✅ | ➖ 导出视频 / 实况照片；iPad 用「壁纸展示模式」 |
| 桌面翻页联动 | ✅ | ❌ iOS 无对应信号（改为设备倾斜视差） |
| 场景（Scene）渲染 | 大部分支持 | 🚧 P2（当前按图片/视频处理，转换说明见文档） |
| 网页 / 应用类作品 | ❌ | ❌（同样拒绝，文案一致） |

## 快速开始

**没有 Mac？** 不需要。用 GitHub Actions 的 macOS 机器编译，回到 Windows 用 Apple ID 签名安装到 iPad。

- **一步步照着做**：[完整操作手册](Docs/08-walkthrough.md)（从建仓库到 iPad 上跑起来，10 个阶段）
- 只想看原理和取舍：[没有 Mac 怎么构建和安装](Docs/07-build-without-mac.md)

有一台 Mac 时：

```bash
# 1. 重新生成工程（新增/删除源文件后都要跑）
python3 Tools/generate_project.py

# 2. 生成图标与颜色（已生成，改了配色才需要）
python3 Tools/make_assets.py

# 3. 打开并运行
open WallpaperMobile.xcodeproj
```

在 Xcode 里选择 `WallpaperMobile` target → Signing & Capabilities → 选自己的 Team，
然后选 iPad 模拟器或真机运行。**Steam 连接需要真机或能访问 Steam 的网络**。

只想要一个未签名 IPA（交给 Windows 侧签名）：

```bash
bash Tools/make_unsigned_ipa.sh    # 需要 macOS
```

## 目录

```
WallpaperMobile/
  App/          应用入口、路由、设计令牌、Toast、图片缓存
  Core/         与平台无关的模型、查询、筛选、效果设置、持久化
  Steam/        CM 协议、登录、工坊服务、CDN 清单与分块、下载器
  Store/        账号、库、下载队列、发现页模型
  Features/     发现、详情、筛选、收藏、已保存、播放器、设置、导出、展示模式
  ThirdParty/   zstd 解码器、LZMA1 解码器（BSD-3 / public domain）
WallpaperMobileTests/  查询/筛选/效果/清单解析单元测试
Tools/         工程生成、图标生成、编解码器自测
Docs/          移植报告、构建说明、平台限制、路线图、规格书
```

## 文档

| 文档 | 内容 |
| --- | --- |
| [移植报告](Docs/01-port-report.md) | APK 勘察、协议线上验证、1:1 移植清单、风险登记册 |
| [构建与运行](Docs/02-build-and-run.md) | Xcode 设置、常见编译/运行错误、iPad 验收清单 |
| [**完整操作手册**](Docs/08-walkthrough.md) | **从零到 iPad 安装：建仓库、跑 CI、签名、验收、续签、排错** |
| [没有 Mac 怎么构建](Docs/07-build-without-mac.md) | GitHub Actions 编译 + Windows 签名安装（免费 Apple ID 也可） |
| [iOS 平台限制](Docs/03-ios-limits.md) | 为什么没有动态壁纸、替代设计、评审注意 |
| [路线图](Docs/04-roadmap.md) | P1.5 设备验证项、P2 场景引擎拆解、P3 |
| [验证记录](Docs/05-validation.md) | 已执行/未执行的验证与复现命令 |
| [代码对照表](Docs/06-code-map.md) | Android 文件 ↔ iOS 文件索引 |
| [规格书](Docs/specs/) | UI / 数据 / 场景三份移植规格（中文） |
| [第三方声明](Docs/THIRD_PARTY_NOTICES.md) | zstd、LZMA、zlib、上游 MIT |

## 数据与隐私

- Steam 密码只在登录时发送给 Steam，不落盘；刷新令牌存在 **Keychain**（`AfterFirstUnlock`）。
- 下载内容保存在应用沙盒 `Application Support/WallpaperMobile/`，卸载即删，不进相册（除非你主动导出）。
- 没有第三方 SDK、没有统计上报、没有自有服务器：只连 Steam 官方 CM 与 CDN。

## 许可

应用源代码沿用上游 MIT 许可。内置的 zstd（BSD-3-Clause）与 7-Zip LZMA（public domain）
声明见 [THIRD_PARTY_NOTICES](Docs/THIRD_PARTY_NOTICES.md)。WallpaperMobile 与 Valve、Steam、
Wallpaper Engine 无关联；创意工坊作品版权归原作者，请只在你有权使用的范围内下载。