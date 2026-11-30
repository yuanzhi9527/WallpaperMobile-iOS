# 移植报告：从 APK 到原生 iOS

本文记录「怎么把 `WallpaperMobile-0.5.22.apk` 变成 iOS 工程」的完整判断链，包括证据、
取舍和仍然存在的风险。所有结论都可以在本仓库里复核。

## 1. 输入物勘察

| 项 | 结果 |
| --- | --- |
| APK | 15.9 MB，`dev.workshopvideo`，5 个 dex（`classes.dex` … `classes5.dex`），`resources.arsc`，无 `res/layout`（界面全程序化搭建） |
| 原生库 | 只有 `libzstd-jni-1.5.7-6.so`（arm64-v8a / armeabi-v7a / x86_64），其余全是 Java |
| 关键资产 | `assets/demo-scene.zip`、`scene-script-runtime.js`、`we-shader-translator.js`、`we-blending.glsl`、`licenses/*` |
| 依赖（`android/dependencies.lock.json`） | JavaSteam 1.8.0、protobuf-java、okhttp、zstd-jni、xz、guava、media3 1.5.1、androidx.javascriptengine |
| 源码 | GitHub 公开仓库，**MIT**，1391 KB，305 个文件，Java 源码约 9.1 万行（含测试/工具） |

结论：这不是一个可以「转换」的 APK，而是一个可以**重写**的应用。有源码且是 MIT，这是最有利的情况。

## 2. 为什么 iOS 不可能直接运行

1. dex 需要 ART/JVM，iOS 只允许 AOT 编译的原生代码（JIT 也被禁止）。
2. 应用逻辑深度依赖 Android 框架：`WallpaperManager` / `WallpaperService`（动态壁纸）、
   `MediaCodec` / `MediaExtractor`、`android.graphics`、`AccessibilityService`（桌面翻页同步）、
   前台服务与通知、`AndroidKeyStore`。
3. 唯一可复用的二进制是 zstd 解码器的 C 源码（jni 封装不可用），LZMA 由 xz 提供、也没有 iOS 产物。

因此本工程是**按模块重写**，并把「平台无关的核心」逐行移植以保持行为一致。

## 3. 平台无关核心：1:1 移植

这些类在 Android 侧本来就与框架解耦，移植时保留了字段、阈值、文案和算法：

| Android | iOS | 说明 |
| --- | --- | --- |
| `core/WorkshopQuery` | `Core/WorkshopQuery.swift` | 排序枚举 10→11/11→12/12→9 的翻译、时间窗按 Asia/Shanghai 当日 0 点、`end=day+86399`、校验顺序、单品直达正则 |
| `core/WeFilters` | `Core/WeFilters.swift` | 25 个题材 + 4 个功能标签 + 6 组 25 个分辨率；「取消勾选=排除」；整组被排除时从 wire 里移除（题材补回 `Unspecified`） |
| `EffectOptions` 钳位表 | `Core/EffectOptions.swift` | 每个滑块的真实上下界、`fps` 30→120 的历史迁移、`layerN` 只保留非恒等项 |
| `WorkshopPages` / `FavoriteIndex` | `WorkshopPages` / `LibraryStore` | `total==0 → 1 页`、`ceil(total/30)`；收藏按 itemId 去重 |
| `core/WorkshopComments` | `SteamMessages.swift` | `Community.GetCommentThread#1` 字段号、BBCode 清洗、隐藏/删除过滤 |
| chunk 级断点续传 | `WorkshopDownloader.swift` | Adler-32 跳过已存在块、整文件 SHA-1 才发布、失败删 `.partial` |
| 任务状态机 | `SavedItem` + `DownloadManager` | `queued→preparing→downloading→saving→saved`，暂停/取消/重试语义 |
| 文案 | 各界面文件 | 错误与空态文案与 Android 逐字一致（见 `Docs/specs/01-ui.md`） |

## 4. 必须重写的层：Steam 协议

Android 用 JavaSteam 1.8.0 连 Steam CM（WebSocket + protobuf + 统一消息 + 内容 CDN）。
iOS 没有等价物，所以本工程实现了一个**最小但完整**的客户端：

```
wss://<cm>:443/cmsocket/                     ← 二进制帧
[u32 emsg|0x80000000][u32 header_len][CMsgProtoBufHeader][body]
CMsgMulti(1) { size_unzipped, gzip([u32 len][envelope]…) }
CMsgClientHello(9805) → CMsgClientLogon(5514) → CMsgClientLogOnResponse(751)
统一消息：EMsg 151 + header.target_job_name="Service.Method#1" + jobid_source
CDN：GetManifestRequestCode → GetServersForSteamPipe → manifest/chunk 分块
```

### 4.1 线上验证（关键证据）

`Tools/probe/steam_client_ref.py` 是同一套协议逻辑的 Python 参考实现，用于在改 Swift 之前
先把线格式钉死。实测（2026-11-30，`cmp1-hkg1.steamserver.net`）：

```
[+] ws connected
[logon] eresult=1
[logon] steamid=0x1a0ce116406046b cell=159
[query] total=3296320 returned=20 next_cursor=None
  - 3848473099 | … | 749.1MB | score=… | hcontent=0x7?… | tags=Video,Anime,…
```

要点：

- **匿名会话足以浏览**（`total=3,296,320` 条），因此「先公开浏览」在 iOS 上同样成立。
- 第一次尝试失败过：不发 `CMsgClientHello(9805)` 时 CM 完全不回包；加上后正常。
- 批量回包是 `CMsgMulti` 且 **gzip 压缩**，必须解压后再按 `[u32 len]` 切包。
- 服务方法名必须带版本后缀（`PublishedFile.QueryFiles#1`），否则不路由。

### 4.2 需要登录才能验证的部分

`GetDepotDecryptionKey` / `GetManifestRequestCode` / CDN 分块下载都需要**拥有 Wallpaper Engine
的账号**，本机没有可用账号，因此这条链路是「按 JavaSteam 与 DepotDownloader 的语义实现 +
逐字段核对 protobuf」，**尚未在真机跑通**。这是当前最大的未验证风险（见 §7）。

## 5. 分块解码：为什么要内置 zstd 与 LZMA

Steam 的 depot 数据块是 `AES-ECB(iv) || AES-CBC(payload)`，payload 的魔数决定压缩方式：

| 魔数 | 格式 | iOS 方案 |
| --- | --- | --- |
| `VSZa` | zstd（8 字节头 + 帧 + 12 字节尾） | 内置 `zstd_single.c`（upstream 单文件解码器） |
| `VZa` | LZMA1（7 字节头 + 5 字节 props + 尾 10 字节） | 内置 7-Zip `LzmaDec.c` |
| `PK\x03\x04` | zip（deflate） | 系统 zlib（`-lz`）+ 本地头解析 |

`Tools/vendor_codecs.py` 负责抓取并内联这些源码（可重复执行、结果确定），`Tools/wmtest.c` 是
独立的自测程序（在 macOS 上 `clang wmtest.c wm_codecs.c LzmaDec.c zstd_single.c` 即可编译）。
本次开发机只有 Windows，用 Swift 工具链自带的 clang 做过 `-fsyntax-only` 级别验证（编译通过，
链接缺 MSVC 运行库），**运行时正确性需在设备上复核**。

## 6. 无法移植的能力与替代设计

| Android 能力 | iOS 现实 | 替代 |
| --- | --- | --- |
| 设置动态壁纸（桌面/锁屏分别设置） | 无公开 API | ① 导出 MP4 到相册；② 生成**实况照片**（iPhone 锁屏可动）；③ iPad「壁纸展示模式」全屏常亮播放 |
| 桌面翻页偏移 / 无障碍精确同步 | 无对应信号 | 只保留 CoreMotion 倾斜视差；删除「桌面翻页」「分段」概念 |
| 前台服务 + 常驻通知下载 | 无 | 前台任务 + 应用内任务区；`BGProcessingTask` 仅作续传提醒 |
| `MediaCodec` 硬解 | AVFoundation | `AVPlayer` / `AVAssetImageGenerator` |
| WebView 内的场景脚本 | 允许，但涉及「下载可执行代码」审核条款 | P2 用 `JavaScriptCore` 执行随作品下发的脚本，首版默认关闭 |
| `AndroidKeyStore` 加密会话 | Keychain | `kSecAttrAccessibleAfterFirstUnlock` |

「壁纸展示模式」是 iPad 特有的补偿设计：全屏、常亮、隐藏状态栏、点击才出控制条，配合
「引导式访问」可以把 iPad 变成一块壁纸屏。这是 iOS 能给到的最接近「动态壁纸」的体验。

## 7. 风险登记册

| 风险 | 影响 | 缓解 |
| --- | --- | --- |
| 工程未经 Xcode 编译 | 首次构建可能有若干编译错误 | 代码限定在保守的 SwiftUI/Foundation API；提供 `Tools/validate_project.py` 静态检查；文档给出常见错误的修法 |
| CDN 下载链路未实测 | 下载可能失败 | 协议逐字段核对；错误信息保留 Steam 原始 EResult；节点轮转与 token 重取已实现 |
| LZMA/zstd 运行时未实测 | 部分作品无法解码 | 解码器为上游源码；失败时报「未知的压缩格式/解码失败」而不是崩溃 |
| 实况照片元数据轨 | 可能被 Photos 拒绝 | 失败自动回退为「导出视频 + 静帧」 |
| 场景（Scene）未实现 | 场景类作品只能当封面/视频 | P2 路线图；UI 明确标注「场景渲染将在后续版本提供」 |
| App Store 审核（下载可执行脚本） | 可能被拒 | 首版不执行作品脚本；P2 需评估 4.7 条款 |

## 8. 与 Android 的差异清单（有意为之）

1. **不再有「桌面/锁屏」范围选择**：导出只有一种产物，设置路径交给系统。
2. **播放器去掉音量手势**（iOS 不允许改系统音量），右半屏改为快进/快退。
3. **下载不再有系统通知**，改为应用内任务区 + 角标。
4. **收藏、筛选、库** 从 SharedPreferences 改为 JSON 文件（原子写），语义不变。
5. **评论作者名** 显示 SteamID（未接 `Player.GetPlayerLinkDetails`，避免多一条未验证链路）。
6. **场景内容** 当前按「整包下载 + 标记待转换」处理，不做转换。

## 9. 复现步骤

```bash
# 线格式验证（无需账号）
python3 Tools/probe/steam_client_ref.py cmp1-hkg1.steamserver.net

# 重新抓取解码器源码
python3 Tools/vendor_codecs.py

# 生成工程
python3 Tools/generate_project.py

# 静态检查（括号、引用、缺失符号的粗筛）
python3 Tools/validate_project.py
```