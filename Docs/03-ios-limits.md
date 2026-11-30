# iOS 平台限制与设计取舍

这份文档解释「为什么 iOS 版和 Android 版不完全一样」。所有取舍都是为了在**没有越狱、
不违反 App Store 条款**的前提下，尽可能保留原应用的价值。

## 1. 动态壁纸：iOS 没有这个能力

Android 的 `WallpaperService` 允许应用长期持有桌面/锁屏的渲染 surface，并接收翻页偏移。
iOS 的壁纸由系统独占：

- 主屏幕壁纸**只能是静态图**（或系统「透视」视差，由陀螺仪驱动，应用不可控制）。
- 锁屏壁纸在 iPhone 上支持**实况照片**（长按播放一次），iOS 17 起也支持「照片随机播放」，
  但都不提供 API 让第三方应用「安装」壁纸。
- iPadOS 的锁屏同样不支持会动的壁纸。

因此 iOS 版把「设为壁纸」拆成三个可用能力：

| 能力 | 实现 | 适用 |
| --- | --- | --- |
| 导出视频 | `PHAssetCreationRequest.addResource(.video)` 写入相册 | 所有设备；可做「照片随机播放」的素材 |
| 导出实况照片 | 静帧（带 `17` maker tag）+ `.mov`（带 `still-image-time` 元数据轨）+ 同一 asset identifier | iPhone 锁屏 |
| 壁纸展示模式 | 应用内全屏循环播放、常亮、隐藏状态栏、点击出控制条 | iPad（配合「引导式访问」当壁纸屏/数码相框） |

UI 上不会再出现「桌面/锁屏」范围选择或「应用到当前壁纸」，因为这两个概念在 iOS 不存在。

## 2. 桌面翻页联动：没有信号

Android 版通过 `WallpaperManager` 的 `xOffset` 或无阻碍服务读取桌面翻页位置，实现「左右翻页时
背景跟着移动」。iOS：

- 没有公开 API 读取主屏页数或偏移；
- 读屏内容（`UIScreen.capturedDidChangeNotification` 之外）不可行。

替代：只保留 `CMMotionManager` 的**设备倾斜视差**。`WallpaperMotion.scroll` 仍然保留在模型里
（未来若接入「桌面页」模拟视图可用），但 UI 不再暴露翻页/分段设置。

## 3. 下载：没有常驻前台服务

Android 用前台服务 + 通知栏进度。iOS：

- 前台时用 `Task` 跑下载，进入后台后系统会挂起应用；
- 断点续传的语义因此更重要：回到前台后从 `.partial` 继续（chunk 级 Adler-32 校验，不会重下）。
- 需要在后台继续时，可以接 `BGProcessingTask`（本工程预留了语义，但默认不申请后台模式，
  以避免审核时被问「为什么需要后台网络」）。

## 4. 播放器手势

| Android | iOS | 原因 |
| --- | --- | --- |
| 左半屏上下滑 = 亮度 | 保留（`UIScreen.main.brightness`，退出还原） | 可写，但属于「应用内亮度」 |
| 右半屏上下滑 = 音量 | 改为水平拖动快进/快退 | iOS 不允许应用改系统音量 |
| 双指缩放画面 | 保留 | — |
| 长按 2× 加速 | 保留 | — |

## 5. 场景（Scene）与脚本：分阶段

Android 版把 Wallpaper Engine 的 `scene.pkg` 在下载期转换成扁平运行时包（PNG 图层 + GLSL ES），
再用 OpenGL ES + WebView 里的 JS 运行时渲染。

iOS 侧的技术选择：

- **图形**：仍用 OpenGL ES 3.0（`EAGLContext`，iOS 仍随系统提供，标为 deprecated 但可用），
  这样作者着色器经同一份 `we-shader-translator.js` 翻译后可直接复用，不必重写 HLSL→MSL。
- **脚本**：`JavaScriptCore`（进程内、无 WebView），并把「不等待渲染线程」的隔离策略照搬
  （脚本结果只用于下一帧，超时即停跑）。
- **风险**：App Store 审核指南 4.7 对「下载并执行代码」有额外要求。首版**不执行**作品脚本，
  场景作品按「整包下载 + 待转换」处理，UI 明确提示，等 P2 再评估。

## 6. 账号与安全

- 密码只在内存里用于一次 RSA 加密（`Security.framework`，PKCS#1 v1.5），随后立即丢弃。
- 刷新令牌存 Keychain（`kSecAttrAccessibleAfterFirstUnlock`），不使用 `UserDefaults`。
- 没有自建服务器：登录、查询、下载全部直连 Steam 官方端点。

## 7. 与 Android 版一致的部分（刻意保留）

- 只支持「视频 / 图片 / 场景」，拒绝「网页 / 应用」并给出同样的中文提示。
- 默认过滤 `Questionable` / `Mature` / `Unspecified`，筛选器语义（取消勾选 = 排除）完全一致。
- 下载前的空间检查、大小上限（视频 128 GiB / 包 2 GiB）、失败文案一致。
- 评分、评论、收藏、播放进度、效果设置的字段与取值范围一致。

## 8. 已知不可为之事

1. 无法把视频设为系统动态壁纸（任何第三方应用都不行）。
2. 无法读取主屏页数/偏移，因此没有「翻页联动」。
3. 无法在后台无限期下载。
4. 无法播放 Wallpaper Engine 的 3D 模型、音频响应类作品（Android 版同样不支持）。