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

### 7. 类型检查（本机不可用）

试图在本机跑 `swiftc -typecheck` 需要 Windows 上的 Swift SDK + MSVC 头文件，结果因
`x86intrin.h` 缺失（本机只有 VS2010 的头文件）而无法完成，`Tools/windows/shim/` 下留了
一个 shim 供有完整 VS 的环境复用。**类型检查由 CI 的 macOS runner 承担**。

## 已编写、但需要在 macOS 上执行

| 项目 | 命令 | 说明 |
| --- | --- | --- |
| 单元测试 | ⌘U 或 `xcodebuild test -scheme WallpaperMobile -destination 'platform=iOS Simulator,...'` | 4 个测试文件，覆盖查询/筛选/效果/清单解析 |
| 类型检查 + 编译 | `xcodebuild -scheme WallpaperMobile -destination generic/platform=iOS build` | 首次可能需要按 `02-build-and-run.md` 修少量错误 |
| 编解码自检 | 启动应用（DEBUG） | `CodecSelfTest` 会解码 `Resources/CodecVectors` 里的 zstd/LZMA 向量，失败会弹提示 |

## 明确未验证（风险清单）

1. **类型检查 / 链接**：本机只能做到语法解析（47 个文件全部通过），没有跑过完整
   `swiftc -typecheck` 与链接。首次 CI 构建仍可能出现"成员不存在 / 类型不匹配"类错误。
2. **CDN 下载全链路**：需要拥有 Wallpaper Engine 的 Steam 账号。协议按 JavaSteam +
   DepotDownloader 的语义实现并逐字段核对 protobuf，但**没有跑通真实下载**。
3. **LZMA/zstd 运行时**：源码编译通过，解码正确性只能靠设备自检或 `wmtest`。
4. **实况照片**：`LivePhotoBuilder` 的元数据轨写法来自公开实现，未在设备上验证；
   失败会自动回退为视频导出。
5. **UI 细节**：文案与数值来自规格书，但实际排版/滚动手感需在模拟器上核对。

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