# 代码对照表（Android → iOS）

维护移植版本时最常问的问题是「这段逻辑原来在哪个 Java 文件里」。下表给出双向索引。

## 核心（平台无关）

| Android | iOS | 备注 |
| --- | --- | --- |
| `core/WorkshopQuery.java` | `Core/WorkshopQuery.swift` | 请求拼装、校验、日期窗、单品正则 |
| `core/WeFilters.java` | `Core/WeFilters.swift` | 标签体系、勾选语义、wire 归一 |
| `core/WorkshopPages.java` | `WorkshopPages`（同上文件） | 页数计算、跳页解析 |
| `core/WorkshopComments.java` | `Steam/Messages` + `SteamSession.comments` | BBCode 清洗、分页 |
| `WallpaperContent.java` | `Core/Models.swift`（`SavedItem` / `WorkshopItem`） | 字段与默认值 |
| `WallpaperEffects.java` + `EffectOptions` | `Core/EffectOptions.swift` | 钳位表、`EffectMotion` |
| `WallpaperStore.java` | `Store/LibraryStore.swift` + `Core/Persistence.swift` | JSON 落盘替代 SharedPreferences |
| `WallpaperFiles.java` | `AppPaths` | 目录与清理 |
| `core/FavoriteIndex.java` | `LibraryStore` 收藏区 | 按 itemId 去重 |
| `core/DownloadTasks.java` | `Store/DownloadManager.swift` | 串行队列 + token 语义 |
| `core/VideoFiles.java` | `WorkshopDownloader` + `SteamCrypto.sha1Hex(fileAt:)` | 校验/提升 |
| `core/WorkshopAssets.java` | `WorkshopDownloader.pickPayload` | 选主文件（project.json → 媒体文件） |
| `core/ContentArchive.java` | *P2* | PKG/LZ4 容器 |
| `core/TexturePixels.java` | *P2* | TEX 解码 |

## Steam 网络

| Android | iOS |
| --- | --- |
| JavaSteam `SteamClient` / `CMClient` / `Envelope` | `Steam/SteamSession.swift` + `Steam/Proto.swift` |
| JavaSteam `SteamUnifiedMessages` | `SteamSession.call(_:_:)` |
| JavaSteam `SteamUser.logOn` | `Steam/SteamMessages.swift`（`SteamLogon`） |
| JavaSteam `SteamAuthentication` | `SteamSession.beginPasswordLogin` / `pollAuthorization` |
| `core/SteamWebSocket.java` | `URLSessionWebSocketTask`（在 `SteamSession.openSocket`） |
| `core/SteamSession.java` | `SteamSession` + `Store/AccountStore.swift` |
| `core/SteamCdn.java` | `Steam/SteamCDN.swift` |
| `core/WorkshopDownload.java` | `Steam/WorkshopDownloader.swift` |
| `core/WorkshopRangeReader.java` | 未实现（P3，在线播放） |
| JavaSteam `DepotManifest` | `Steam/DepotManifest.swift` |
| JavaSteam `DepotChunk` | `Steam/SteamCDN.swift`（`DepotChunkDecoder`） |
| JavaSteam `VZipUtil` / `VZstdUtil` | `ThirdParty/wm_codecs.c` + `Steam/Codecs.swift` |

## 界面

| Android | iOS |
| --- | --- |
| `MainActivity`（发现/收藏/已保存） | `Features/Discover`、`Features/Favorites`、`Features/Saved` |
| `Ui.java`（设计令牌） | `App/Theme.swift` |
| `AppSheet.java` | `SheetCard`（Theme.swift） |
| `DetailSheet`（详情弹层，Java 内联） | `Features/Detail/DetailSheet.swift` |
| 评论列表 | `Features/Detail/CommentsSheet.swift` |
| `FilterPanel.java` | `Features/Discover/FilterSheet.swift` |
| `SavedLibraryView.java` | `Features/Saved/SavedView.swift` |
| `VideoPlayerActivity.java` | `Features/Player/PlayerView.swift` |
| `WallpaperSetupActivity.java` | `Features/Setup/WallpaperSetupView.swift` |
| `EffectPanel.java` | `Features/Setup/EffectPanelView.swift` |
| 账号/登录/Guard 弹层 | `Features/Account/AccountSheet.swift` |
| 通用设置 / 关于 | `Features/Settings/*` |
| `WallpaperPreviewActivity.java` | `WallpaperPreviewSurface`（在 Setup 文件内） |
| —（iOS 新增） | `Features/Display/AmbientPickerSheet.swift` + `AmbientWallpaperView.swift` |
| —（iOS 新增） | `Features/Export/WallpaperExporter.swift` + `LivePhotoBuilder.swift` |

## 平台服务替换

| Android | iOS |
| --- | --- |
| `WallpaperManager` / `WallpaperService` | 无；导出到照片 + 展示模式 |
| `VideoWallpaperService.java` | `PlayerView`（前台）/ `AmbientWallpaperView` |
| `VideoDownloadService.java` | `DownloadManager`（前台任务） |
| `MediaMetadataRetriever` | `AVAsset` / `AVAssetImageGenerator` |
| `BitmapFactory` / `ImageDecoder` | `ImageIO` / `UIImage` |
| `android.graphics.Canvas` | SwiftUI / `CGContext` |
| `AndroidKeyStore` | Keychain（`Core/Persistence.swift`） |
| `SharedPreferences` | JSON 文件 + `UserDefaults`（小配置） |
| `WebView` 脚本引擎 | *P2* `JavaScriptCore` |
| `OpenGL ES`（`SceneGpu`） | *P2* `EAGLContext` |

## 场景相关（P2 待移植）

| Android | 计划文件 |
| --- | --- |
| `SceneAdapter.java`（转换器） | `Core/Scene/SceneAdapter.swift` |
| `SceneGpu.java` / `ScenePainter.java` | `Render/Scene/SceneRenderer.swift` |
| `SceneEffects.java` / `SceneEffectRunner.java` | `Render/Scene/EffectRunner.swift` |
| `SceneScripts.java` + `assets/scene-script-runtime.js` | `Render/Scene/ScriptHost.swift` |
| `SceneParticles.java` / `Particles.java` | `Render/Scene/Particles.swift` |
| `PuppetModel.java` / `PuppetSkeleton.java` | `Render/Scene/Puppet.swift` |
| `SceneText.java` | `Render/Scene/TextLayer.swift` |