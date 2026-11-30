# 验证记录

本工程在没有 macOS/Xcode 的 Windows 机器上完成，因此把「能验证的」和「不能验证的」分开写清楚。
你可以按下面的命令逐条复现。

## 已实际执行并通过

### 1. APK 勘察

```powershell
Expand-Archive WallpaperMobile-0.5.22.apk -DestinationPath apk
```

结果：15.9 MB；`classes.dex`…`classes5.dex`（5 个，约 39 MB 合计）；`resources.arsc`；
原生库只有 `lib/{arm64-v8a,armeabi-v7a,x86_64}/libzstd-jni-1.5.7-6.so`；`assets/` 含
`scene-script-runtime.js`、`we-shader-translator.js`、`we-blending.glsl`、`demo-scene.zip`；
无 `res/layout`。

### 2. 源码与依赖核对

从 GitHub 取了 `main` 分支源码（commit `89f4b40`，MIT）。`android/dependencies.lock.json`
确认 JavaSteam 1.8.0 / protobuf 4.31 / okhttp 5.3 / zstd-jni / xz / media3 1.5.1。
JavaSteam 的 `Envelope`/`ClientMsgProtobuf`/`SteamUser`/`SteamUnifiedMessages` 源码逐段读过后
才动手写 Swift。

### 3. Steam 线格式联网验证（关键）

```powershell
python Tools/probe/steam_client_ref.py cmp1-hkg1.steamserver.net
```

实际输出：

```
[+] ws connected
[logon] eresult=1
[logon] steamid=0x1a0ce116406046b cell=159
[query] total=3296320 returned=20 next_cursor=None
```

结论：匿名登录、`PublishedFile.QueryFiles#1`、`CMsgMulti`(gzip) 拆包、`jobid_target` 关联
全部成立。过程中还确认了两个易错点：

- 不发 `CMsgClientHello(9805)` 时 CM 不回任何包（第一次探测 20 秒超时）；
- 回包是 gzip 压缩的 `CMsgMulti`，解压后是 `[u32 len][envelope]` 序列。

样本条目（同日查询，节选）：

```
3848473099  Web/Anime   0.7 MB
3848472543  Web/Girls   8.1 MB
3848472111  Video      192.2 MB
3848472107  Video      274.8 MB
3848471688  Video       1.5 MB
```

> 说明：查询结果里的 `file_url` 全部为空 —— Wallpaper Engine 的工坊内容确实只能走 depot
> 清单下载，这也解释了为什么 iOS 端必须实现 CM + CDN，而不能用「公开 UGC 直链」抄近路。

### 4. 解码器源码可编译性

```powershell
clang -O1 -Wno-deprecated-declarations -fsyntax-only ^
  wm_codecs.c LzmaDec.c zstd_single.c
```

`LzmaDec.c`、`zstd_single.c`（内联了 11 个翻译单元，982 KB）、`wm_codecs.c` 编译通过
（只有 `ZSTD_DEPS_NEED_MALLOC` 重复定义的告警）。链接阶段因本机缺少 MSVC 运行库
（`libcpmt.lib` 只有 x86 版本）失败，**未做运行时解码验证**。

`Tools/wmtest.c` 是自测程序，在 macOS 上可直接：

```bash
cd WallpaperMobile/ThirdParty
clang -O1 -I. ../Tools/wmtest.c wm_codecs.c LzmaDec.c zstd_single.c -o wmtest
./wmtest lzma <propsHex> <payload.lzma> <payload.bin>
./wmtest zstd <payload.zst> <payload.bin>
```

### 5. 工程静态检查

```powershell
python Tools/generate_project.py
python Tools/validate_project.py
```

检查项：pbxproj 内对象引用完整性、源文件是否都进入 target、Swift 花括号/圆括号配平、
U+FFFD 乱码、RootView 依赖的视图类型是否存在、模块 import 是否缺失、重复类型声明。

当前结果：`0 problems`（在最后一次生成工程后运行）。

### 6. Swift 语法解析（真编译器，非自制检查）

装了 Swift for Windows 6.4.3 之后，本机可以跑 Swift 的**语法解析器**：

```powershell
python Tools\parse_swift.py
# using C:\Users\zjw\AppData\Local\Programs\Swift\Toolchains\6.4.3+Asserts\usr\bin\swift-frontend.exe
# parsed 47 file(s), 0 failure(s)
```

`-parse` 是真编译器前端，能抓出自制脚本看不到的错误：闭包不配平、字符串字面量未闭合、
参数列表缺逗号、泛型括号错位等。已用一个人为破坏的文件验证过它会报错（
`error: expected '}' in struct`），不是"永远通过"的空检查。

局限：`-parse` **不做类型检查**，所以"成员不存在 / 少 import / 类型不匹配"这类错误
仍要靠 CI 的 `xcodebuild` 发现。

### 7. 类型检查（本机不可用，已由 CI 完成）

本机试图跑 `swiftc -typecheck` 需要 Windows 上的 Swift SDK + MSVC 头文件，因 `x86intrin.h`
缺失（本机只有 VS2010 的头文件）无法完成；`Tools/windows/shim/` 留了个 shim 供有完整 VS
的环境复用。**类型检查与链接由 CI 的 macOS runner 承担，已通过。**

## CI 实测结果（2026-11-30）

仓库：<https://github.com/yuanzhi9527/WallpaperMobile-iOS>，runner `macos-15`，Xcode 26.3。

| 项目 | 结果 |
| --- | --- |
| `静态检查`（ubuntu） | ✅ 工程生成、pbxproj 引用、编解码器回归全部通过 |
| `构建未签名 IPA` | ✅ **BUILD SUCCEEDED**，产出 1.42 MB 的 `WallpaperMobile-unsigned.ipa` |
| `单元测试` | ✅ **41 tests, 0 failures**（TEST SUCCEEDED） |
| Release 发布 | ✅ 资产可匿名下载，sha256 与构建日志一致 |

产物核对（`python3 Tools/probe/fetch_ipa.py`）：

```
size       : 1.45 MB
sha256     : cb41bdd47bc7551e11c6b9e2390ae47bb8ef4c511f99c581179abd32d1c69177
bundle id  : dev.workshopvideo.WallpaperMobile
version    : 0.5.22 (1)
min iOS    : 17.0
platform   : iPhoneOS
executable : 6.1 MB  magic cf fa ed fe (Mach-O 64)  arch arm64
code signed: False   (正确：留给 Sideloadly 重签)
provisioned: False
```

### 这一轮修掉的真实缺陷（全部由 CI 日志定位）

| # | 症状 | 根因 | 修复 |
| --- | --- | --- | --- |
| 1 | `Unable to find module dependency: 'XCTest'` | 测试目录名以主目录名开头，源文件被编进 app target | 生成器改用带分隔符的前缀判断 |
| 2 | 16 个编译错误（proto/AVFoundation/Codable） | `raw.data` 当成字节、`littleEndian` 是只读、`EResult` 要 Int32、可选链、`Hashable` 缺链、`AVAssetWriter.currentTime` 不存在 | 逐个改；`ProtoReader` 暴露 `raw`；LivePhoto 用 `AVMetadataIdentifier(rawValue:)` + 末帧 PTS |
| 3 | `SavedItem` 不符合 `Encodable` | `previewURL` 属性 vs `previewUrl` 键，自动合成失败 | 手写 `encode(to:)`，并加 `Tools/check_codable.py` 巡检 |
| 4 | `memset` 隐式声明 | `wm_gzip.c` 漏 `<string.h>` | 补头文件 |
| 5 | arm64 链接失败（`_ZSTD_XXH64*` 未定义） | 单文件生成器漏了上游 `XXH_INLINE_ALL` 等宏，xxHash 变成外部符号 | 对齐上游 `zstddeclib-in.c` 的宏；加 CI 回归检查 |
| 6 | 5 个单元测试失败 | 4 个是测试期望写错（上海时区 epoch、页码边界、excluded 优先级），1 个是模型真问题（`pan`/`motionMode` 可能矛盾） | 修测试 + 让 `normalized()` 统一 `motionMode` 与 `pan`/`gyro` |


### 真机反馈的三个 bug（第二轮修复）

| # | 现象 | 根因 | 修复 |
| --- | --- | --- | --- |
| 7 | 点「在线播放」只弹 在线播放暂未接入此版本 | 该按钮从未实现，只有一条 toast | 新增 WorkshopStreamLoader：用 AVAssetResourceLoader 按字节范围从 depot 取块，AVPlayer 边拉边播；PlayerView 增加 .online(WorkshopItem) 来源 |
| 8 | 杀掉 App 重进后登录状态消失 | KeychainStore.save 忽略 OSStatus；侧载重签的应用常拿不到 keychain 权限（errSecMissingEntitlement）→ token 从未落盘。另外 token 以账号名为 key，账号为空时读不到 | token 改为固定 key（
efreshToken）；校验 OSStatus 并在失败时写入 Application Support/credentials.token（NSFileProtectionCompleteUntilFirstUserAuthentication）；
estore() 加一次重试，回到前台时再试一次；仍失败则退回匿名浏览 |
| 9 | 下载报「该作品未提供 Steam 内容清单」 | DownloadManager 从 SavedItem 重建 WorkshopItem 时没有带 contentHandle，download() 的第一个守卫直接抛错，根本没走到 GetDetails | SavedItem 增加并持久化 contentHandle；download() 改为先取详情再判断，只有真的拿不到清单才报错 |

新增 7 个单元测试固定住「字节范围→分块」的映射（StreamingTests）：越界、跨块、块边界、乱序块，以及容器类型白名单（WebM/AVI 明确拒绝）。

## 仍然未验证（需要在设备上做）

| 项目 | 原因 | 如何验证 |
| --- | --- | --- |
| CDN 完整下载 | 需要拥有 Wallpaper Engine 的 Steam 账号 | 装到 iPad → 登录 → 下载一个视频作品 → 能播放即通过 |
| LZMA/zstd 运行时正确性 | 需要真实 depot 分块或设备 | 启动时的 `CodecSelfTest` 会解码内置向量，失败会弹提示 |
| 实况照片 | 需要真机相册 | 「设为壁纸 → 视频壁纸 → 导出」，去「照片」看是否能长按播放 |
| 登录 / Guard | 需要真实账号 | 账号胶囊 → 登录 |
| UI 手感 / iPad 分屏 | 需要真机或模拟器 | 按 [02-build-and-run.md](02-build-and-run.md) 的验收清单 |

## 复现清单（一次跑完）

```bash
# 1. 协议
python3 Tools/probe/steam_client_ref.py cmp1-hkg1.steamserver.net

# 2. 解码器源码
python3 Tools/vendor_codecs.py

# 3. 图标/颜色
python3 Tools/make_assets.py

# 4. 编解码向量
python3 Tools/make_codec_vectors.py

# 5. 工程
python3 Tools/generate_project.py
python3 Tools/validate_project.py
```