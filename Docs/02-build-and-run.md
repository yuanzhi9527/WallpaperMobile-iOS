# 构建与运行

本工程是标准 Xcode 工程（`objectVersion 56`，可用 Xcode 15.4+ 打开，推荐 16.x）。
没有 Swift Package 依赖、没有 CocoaPods，克隆下来即可构建。

## 1. 环境

| 项 | 要求 |
| --- | --- |
| macOS | 14 或更新（Xcode 16 要求） |
| Xcode | 16.0+（iOS 17 SDK） |
| 设备 | iPhone / iPad，iOS 17.0+；模拟器可跑界面，**但连不上 Steam 的部分功能请用真机** |
| 网络 | 需能访问 `*.steamserver.net:443`、`*.steamcontent.com`、`steamcommunity.com`、`images.steamusercontent.com` |

## 2. 首次构建

```bash
python3 Tools/generate_project.py     # 如已存在 .xcodeproj 可跳过
open WallpaperMobile.xcodeproj
```

1. 选中左侧 `WallpaperMobile` 工程 → TARGETS → `WallpaperMobile` → **Signing & Capabilities**
   → Team 选你自己的开发者账号；Bundle Identifier 默认 `dev.workshopvideo.WallpaperMobile`，
   如果冲突就改成 `com.<你的名字>.WallpaperMobile`（同时改 `Tools/generate_project.py` 里的
   `APP_BUNDLE_ID` 并重新生成，避免下次被覆盖）。
2. Scheme 选 `WallpaperMobile`，目标选 iPad 模拟器或真机，⌘R。

### 关键构建设置（已写入工程，勿随意改）

| 设置 | 值 | 原因 |
| --- | --- | --- |
| `SWIFT_OBJC_BRIDGING_HEADER` | `WallpaperMobile/WallpaperMobile-Bridging-Header.h` | 让 Swift 看到 C 解码器 |
| `HEADER_SEARCH_PATHS` | `$(SRCROOT)/WallpaperMobile/ThirdParty` | `wm_codecs.h`、`LzmaDec.h`、`7zTypes.h` |
| `OTHER_LDFLAGS` | `-lz` | gzip / raw deflate |
| `SWIFT_VERSION` | `5.0` | 语言模式 5（不是 6），并发检查为 minimal |
| `TARGETED_DEVICE_FAMILY` | `1,2` | iPhone + iPad |
| `GENERATE_INFOPLIST_FILE` | `NO` | 使用仓库里的 `Info.plist`（含相册权限说明） |
| `INFOPLIST_FILE` | `WallpaperMobile/Info.plist` | — |

## 3. 编译错误速查

由于工程是在没有 Xcode 的机器上写的，首次构建**可能**出现少量编译错误。按下面顺序处理：

| 现象 | 原因 | 修法 |
| --- | --- | --- |
| `Cannot find 'wm_gunzip' in scope` | 桥接头没生效 | Build Settings 确认 Bridging Header 路径；Product → Clean Build Folder |
| `'zlib.h' file not found` | 链接了 `wm_gzip.c` 但缺 `-lz` | 确认 `OTHER_LDFLAGS` 含 `-lz` |
| `LzmaDec.c` 报 `Precomp.h` 找不到 | 头文件搜索路径 | `WallpaperMobile/ThirdParty/Precomp.h` 必须存在（仓库已带） |
| `Main actor-isolated ... cannot be referenced` | 并发检查 | 工程已设 `SWIFT_STRICT_CONCURRENCY = minimal`；不要改成 `complete` |
| `Value of optional type must be unwrapped` | 少量可选链 | 按提示加 `?` / `??`，不要改动算法 |
| `Cannot convert value of type 'X' to expected 'Y'`（AVFoundation） | 不同 SDK 小版本差异 | 优先改成本工程里的写法（`loadTracks`、`generateCGImageAsynchronously`） |

如果某个界面文件反复报错且不影响主流程，可以先把该文件从 target 移除（Build Phases →
Compile Sources）以先跑起来，再逐个修。

## 4. 运行与联调

1. 启动后先在「发现」页等首屏：会先建立匿名会话，然后查询第一页。
2. 点右上角账号胶囊 → 登录 Steam（需要拥有 Wallpaper Engine 的账号才能下载）。
   - 有 Steam Guard 会切到验证码 / 设备确认界面。
   - 设备确认需要在手机 Steam App 里点「确认」，界面会自动轮询。
3. 详情页点「下载」，进度出现在「已保存」顶部。
4. 下载完成后长按卡片 → 「设为壁纸」→ 导出视频/实况照片 → 到系统「照片」里设为壁纸。

### 常见运行问题

| 现象 | 排查 |
| --- | --- |
| 一直「连接中…」 | 网络无法访问 `cmp1-*.steamserver.net:443`；换网络或用代理（需全局） |
| 「无法连接 Steam」 | 同上；实现会依次尝试香港/新加坡/西雅图三个 CM 节点 |
| 查询报 `Steam 请求超时` | CM 建立了但统一消息没回；看 Console 的 `SteamSession` 日志 |
| 下载报 `Steam 未授予下载权限` | 账号没有 Wallpaper Engine，或该作品不在清单里 |
| 下载报 `资源块解码失败` | 该作品用了未支持的压缩方式，把错误码贴出来即可定位 |
| 导出实况照片失败 | 正常回退为视频导出；实况照片依赖元数据轨，个别编码不支持 |

## 5. 日志

- Xcode Console 里过滤 `SteamSession` / `DownloadManager`。
- 想复现协议问题，用仓库的 Python 参考客户端直接对比：

```bash
python3 Tools/probe/steam_client_ref.py cmp1-hkg1.steamserver.net "关键词"
```

## 6. 在 iPad 上验证什么

- 横屏/竖屏、Split View 1/3 与 2/3、Stage Manager 自由窗口下侧栏是否按宽度折叠。
- 网格列数：11" 横屏 3–4 列，竖屏 3 列，Split View 窄窗 2 列。
- 长按卡片 = contextMenu；指针悬停时按钮高亮。
- 「壁纸展示模式」：常亮、隐藏状态栏、点击出控制条、切换下一个。

## 7. 发布前检查

- [ ] `Info.plist` 的 `NSPhotoLibraryAddUsageDescription` 文案保留（审核会看）。
- [ ] 隐私清单 `PrivacyInfo.xcprivacy`（可选，但 2024 起建议提供：本应用不采集数据）。
- [ ] App Store 截图：iPad 12.9"/13" 与 iPhone 6.7" 各一套。
- [ ] 审核备注里说明「应用只连接 Steam 官方服务器，不含第三方统计」。