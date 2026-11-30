# 02 数据层规格：库存储 · 设置模型 · 下载 · 工坊查询筛选 · 内容归档

源：`android/src/dev/workshopvideo/**` 与 `android/test*/**`（离线用例反推的不变量）。字段名、数值、中文文案与源码 1:1，Swift 侧不得改写文案或放宽阈值。
全局事实：**无数据库**（无 Room/SQLite）。状态 = 4 个 SharedPreferences（`video`/`wallpaper`/`library`/`player`）+ 应用私有文件 + 两个 JSON 字符串（`jobs`、`favorites`）。一条「任务记录」同时是下载任务与库条目；其 `id`（32 位小写 hex）是文件与 URI 的唯一路径键，`itemId` 是 Steam 作品 ID，二者不可混用。

## 1 持久化

### 1.1 目录（`filesDir` = 私有持久区，`cacheDir` = 可被系统清理）
| 路径 | 用途 / 约束 |
|---|---|
| `filesDir/videos/<id>.video` | 库文件本体（视频 MP4/WebM…、图片、或转换后的场景 ZIP，统一 `.video` 后缀）；`id` 必须匹配 `[0-9a-f]{32}` |
| `filesDir/transfers/<id>/` | 场景下载暂存区；**扁平**、文件名不含作者路径：`<sha1(条目名)>-<sha1(文件哈希)>.part`，另加 `original.bundle`（打包后的原始 ZIP） |
| `filesDir/transfers/<id>.partial` | 单文件（video/image）可续传临时文件；也是场景转换产物的落点，成功后 move 成 `videos/<id>.video` |
| `filesDir/originals/<id>.pkg` | 归档类内容（ZIP/PKGV/PKGM）的**原始包**，供新版转换器/引擎素材变更后离线重转 |
| `filesDir/wallpaper/<32hex>.video` | 已固定壁纸的独立副本（与库文件生命周期无关，库文件删掉仍可继续用） |
| `filesDir/user-textures/<sha1>.png` | `scenetexture` 作者设置里用户选的图；PNG、长边 ≤2048、文件名必须 40 位 hex、读取时体积 ≤64 MiB |
| `filesDir/engine-assets/` + `.manifest` | 用用户自己的 WE 授权下载的引擎素材（仅 `assets/` 前缀）；`.manifest` 文本存 manifestId，缺失=0=未安装 |
| `cacheDir/preview-media/<sha256(url)>.media` | 预览图**原始字节**缓存（GIF/动图不转 JPEG）；写入先 `<name>.media.tmp` 再 rename；≤20 MiB |
| `cacheDir/previews/<id>.jpg` | 视频封面缓存（删除任务时一并删） |
| `cacheDir/discover-snapshot.bin` | 首屏快照：magic `0x57525031` + cacheKey(UTF) + total(long) + count + 每条 `int len + protobuf`；≤8 MiB，count ≤200，单条 ≤512 KiB |
| `cacheDir/<id>-project.json` | 下载期临时 `project.json`，`finally` 删除 |
| `cacheDir/reconvert-<id>/` | 后台重转工作区，结束即删 |
| `java.io.tmpdir/scene-video/<sha1>.mp4` | 重打包场景的图层视频副本（`.part` 落盘后 rename）；7 天未用自动清理 |

### 1.2 SharedPreferences
| 文件 | 键 | 类型 / 默认 |
|---|---|---|
| `video` | `jobs` | String(JSON 数组)，默认 `"[]"` |
| `video` | `favorites` | String(JSON 数组)，默认 `"[]"` |
| `video` | `filters` | String(java Properties 文本)，默认 `""`→默认筛选 |
| `video` | `username` / `session` | String；`session = base64(IV) + ":" + base64(AES-GCM 密文)`，密钥在 AndroidKeyStore 别名 `workshop-video-session` |
| `wallpaper` | `active` / `activeHome` / `activeLock` / `pending` | String(配置 JSON)，缺省 `"{}"` |
| `wallpaper` | `renderedFile1` / `renderedFile2` | String，默认 `""`（桌面/锁屏已出帧证据） |
| `wallpaper` | `diagnostics` | String(JSON 数组)，仅保留最近 24 条 `{time,stage,file,detail}` |
| `wallpaper` | `rejectedKey` / `rejectedReason` | String，默认 `""`（渲染失败黑名单） |
| `wallpaper` | `renderValidationVersion` | String，常量 `"0.5.1"`；不等于它则清空 rejected 并写回 |
| `wallpaper` | `error` / `errorFile` | String，`errorFile` 与当前 `file` 相同才展示 |
| `wallpaper` | `launcherPages` | int，默认 0（系统上报的桌面页数，取最后观测值） |
| `wallpaper` | `generalBatteryStatic` / `generalGesturePaging` / `generalLauncherSync` | boolean，默认全 **true**（全局策略，不进 per-wallpaper effects） |
| `library` | `category` | int，0=视频 / 1=图片与场景，默认 0 |
| `player` | `speed` | float，默认 1 |

补充（`favorites[]` 元素，独立于任务记录）：`itemId`（必填，unsigned 64 且非 0）、`title`、`previewUrl`、`description`、`video`(bool)、`type`、`size`、`created`、`score`、`votesUp`、`votesDown`、`favoriteAt`(收藏时刻 ms，写入时必填)；切换收藏按 `itemId` 全量删重后再插入，缺字段的旧条目直接跳过。

补充（渲染资格 `WallpaperEligibility`，同属可见状态）：内存 LRU 40，键 = `sourceKey`；`rejectedKey/rejectedReason` 是持久化的「实际播放失败」黑名单，`RenderFailure.transientSurface()` 为真时不写黑名单、反而清缓存与键；固定文案「请先完成本地视频下载」「系统不允许设置壁纸」「视频壁纸实际播放失败」需一并移植。资格检查不写任务记录，只影响入口是否可用。

### 1.3 任务记录（`jobs[]` 元素）字段
| 字段 | 类型 | 默认 / 取值 | 说明 |
|---|---|---|---|
| `id` | String | 必填，`UUID.randomUUID()` 去横线 | 文件名、content URI、并发键 |
| `itemId` | String | 十进制，1–20 位，按 unsigned 64 解析 | Steam 作品 ID；`0` 与溢出非法 |
| `title` / `previewUrl` | String | `""` | 展示与预览 |
| `state` | enum | `queued` | 见 2.1 |
| `created` / `savedAt` | long | 建任务 / 保存时刻 | epoch ms |
| `type` | String | 工坊返回的类型（Video/Scene/Web/Application） | UI 展示 |
| `sourceType` | String | `plan.type()` ∈ video/image/scene | 下载计划类型 |
| `kind` | String | `video` | `video` \| `image` \| `scene` \| `animated`；缺省按 `video` 读 |
| `storage` | String | 无 | 新记录保存时写 `private`；旧版记录可能为相册 URI 时代的值 |
| `uri` | String | — | `content://<pkg>.videos/videos/<id>` |
| `legacyUri` / `pendingUri` | String | `""` | 相册旧副本 URI；未完成的 MediaStore 行（启动时删除并移除该键） |
| `size` | long | 0 | 保存后文件字节数（= `temporary.length()`） |
| `done` / `total` | long | 0 | 进度；保存完成时都置 `plan.total()` |
| `sha1` | String | `""` | 保存文件 SHA-1，40 位小写 hex；非空是「可恢复保存」的前提 |
| `name` | String | — | `<净化标题>_<itemId><扩展名>`；标题替换 `[\x00-\x1f<>:"/\\\|?*]`→`_`、trim、≤80 字符，空则 `wallpaper` |
| `message` | String | `""` | 进度/结果文案 |
| `error` | String | `""` | 非空即失败态（UI 优先显示它） |
| `compatible` / `compatibilityReason` | bool / String | `true` / `""` | 兼容性结论 |
| `officialPackage` | bool | `false` | Hydrogen 官方 MPKG 标记 |
| `adapted` | bool | `false` | 是否经过场景适配 |
| `adaptationReport` | String | `""` | 转换说明正文（见 5） |
| `converter` / `engineManifest` | int / long | 47 / 0 | 产出该场景的转换器版本与引擎素材 manifestId |
| `reconvertAttempt` | String | 无 | `"<VERSION>:<engine>"`，失败后不再重试直到版本变化 |
| `converting` | bool | 无 | 后台重转中（库内显示「转换中」，不可设置） |
| `effects` | JSON | `EffectOptions.normalize(null)` | 见 2.2 |
| `wallpaperFit` | bool | `false` | 用户在设置页选的 fit，随任务持久化 |
| `playbackPosition` | int | 0 | 播放器进度 |
| `replaces` | String | 无 | 被替换的旧任务 id；新任务保存成功后 `discard(旧)` |
| `cancelRequested` / `discardRequested` | bool | `false` | 停止意图；`discardRequested` 才允许删文件 |
| `migrationError` | String | `""` | 相册→私有迁移失败原因（库内可重试） |

### 1.4 壁纸配置 JSON（`active`/`activeHome`/`activeLock`/`pending`）
| 字段 | 类型 | 说明 |
|---|---|---|
| `file` | String | `[0-9a-f]{32}\.video`，指向 `filesDir/wallpaper/` |
| `title` | String | 展示名 |
| `fit` | bool | 「适应画面」；与 `pan` 互斥（`alignment=="free"` 时例外） |
| `pan` | bool | 是否允许桌面翻页平移 |
| `sourceKey` | String | `文件绝对路径:长度:修改时间`，用于识别「同一作品的旧一次转换」 |
| `effects` | JSON | 一份完整 options 副本（`pan` 会被改写为快照值） |
| `which` | int | 1 桌面 / 2 锁屏 / 3 两者；仅顶层 `active`、`pending` 带 |
| `beforeMask` / `beforeIds` | int / String | 仅 `pending`：staging 时刻的系统 mask 与 `wallpaperId` 快照，用于诊断 |

`snapshot(config,which)`：复制 `file,title,fit,pan,sourceKey,effects`，写 `which`，再重算 `pan = (which&1)!=0 && (!fit || effects.alignment=="free") && pan`，并把该 `pan` 同步写进 `effects.pan`。**锁屏永远 `pan=false`**（`which&1` 为 0），两屏选择时只有桌面保持平移。
`stage()`：把源文件复制进 `wallpaper/`（随机 UUID 名，要求剩余空间 ≥ size+32 MiB），组配置，`migrate()`，`commit()` 写 `pending`（失败抛「无法保存壁纸配置。」并删新文件），最后 `cleanup()`。
`activate()`：`file` 必须存在；`confirmedTargets = which & installedMask & 3`，为 0 抛「系统尚未在所选屏幕启用 WallpaperMobile，请在系统确认页选择相同范围。」；逐屏写快照（非目标屏仅在键不存在且文件不可用时才写 `"{}"`），顶层写 `which=targets` 的 `active`；`pending.file` 相同时删除 pending。
`cleanup()`：保留集合 = `active`/`pending`/`activeHome`/`activeLock` 的 `file`，其余 `[0-9a-f]{32}\.video` 全删。

### 1.5 版本迁移
- 旧单键 `active`（带 `which` mask）→ 逐屏 `activeHome`/`activeLock`：仅当该屏键不存在、mask 命中、且 `file` 真实存在时写入 `snapshot(legacy,screen)`；**绝不凭空给锁屏造壁纸**（`which=1` 不得产生 `activeLock`）。
- 迁移同时 `remove("previous","previousHome","previousLock","previousComponent")`（旧撤销机制整体废弃，历史副本由 `cleanup()` 回收）。
- 读取 `active(screen)`：先看逐屏键（存在即以它为准，哪怕值是 `"{}"`），否则回退旧 `active` 且 `(which&3)&screen!=0`，否则 `{}`。
- 任务记录迁移：启动时对非 `saved` 且非 `paused`/`error` 的状态统一改 `paused` + `error="上次下载中断，可继续下载。"`；`discardRequested` 的改 `paused` 后 `discard()`；`saving` 且 `storage=private` 且未 `cancelRequested` 的走 `finishPrivateSave`（对 `.partial` 校验并 promote）。
- `filters`：`version=1|2` 可读，写入恒为 `2`；其它版本/解析失败/超长(>65536)/计数越界/自相矛盾 → 静默回落默认查询（`type=Video`）。
- `effects` 旧 `fps` 迁移：没有 `frameRateVersion` 且 `fps==30` 视为旧默认，改 120 并写 `frameRateVersion=2`。
- 旧标签别名：`Animals→Animal`、`Sci-Fi→Sci-fi`、`"720 x 1280"|"1080 x 1920"|"1440 x 2560"|"2160 x 3840"` → 前缀 `Portrait `。
- 相册→私有迁移失败只写 `migrationError`，不阻塞启动；成功且旧 URI 内容 SHA-1 与 `sha1` 一致才删相册副本。

## 2 数据模型与取值范围

### 2.1 枚举（全量）
| 枚举 | 取值 |
|---|---|
| 任务 `state` | `queued`（已建）、`preparing`（恢复会话/取清单）、`downloading`、`saving`（解析/转换/写盘）、`saved`（终态）、`paused`（可续传）、`error`（需手动重试）、`pausing`/`canceling`（停止中的过渡态） |
| `DownloadTasks.Stop` | `NONE`、`PAUSE`、`CANCEL`（序号单调，只升不降） |
| 内容 `kind` | `scene`（ZIP/PKGV/PKGM 可解析包）、`video`、`image`、`animated`（非打包下载且图像可解码为动图时出现，扩展名仍 `.image`，UI 归入「图片与场景」） |
| `plan.type` | `video`、`image`、`scene`（其它类型直接拒绝：「当前不支持 x 类型的运行环境…」） |
| `storage` | `private`、旧版 非 private |
| `motionMode` | `disabled`、`device`、`scroll` |
| `alignment` | `cover`、`fill`、`free` |
| `pageMode` | `auto`、`manual` |
| 壁纸范围 `WallpaperScopes` | `HOME=1`、`LOCK=2`、`BOTH=3`；`flags(choice)`：0→1、1→2、2→3 |
| 工坊类型 `TYPES` | `Scene`、`Video`、`Web`、`Application`（UI 刻意隐藏 Application，计数按 3 显示） |
| 作品分类 `CATEGORIES` | `Wallpaper`（常规壁纸）、`Preset`（预设） |
| 年龄分级 `RATINGS` | `Everyone`、`Questionable`（PG-13）、`Mature`（R-18） |
| 标签 `GENRES`（25） | `Abstract`、`Animal`、`Anime`、`Cartoon`、`CGI`、`Cyberpunk`、`Fantasy`、`Game`、`Girls`、`Guys`、`Landscape`、`Medieval`、`Memes`、`MMD`、`Music`、`Nature`、`Pixel art`、`Relaxing`、`Retro`、`Sci-fi`、`Sports`、`Technology`、`Television`、`Vehicle`、`Unspecified` |
| 功能标签 `UTILITIES` | `Approved`、`Audio responsive`、`Customizable`、`Multi monitor optimized`（三态：必须包含/排除/不限） |
| 分辨率（6 组 25 项） | 宽屏：`Standard Definition`、`1280 x 720`、`1366 x 768`、`1920 x 1080`、`2560 x 1440`、`3840 x 2160`；超宽：`Ultrawide Standard Definition`、`Ultrawide 2560 x 1080`、`Ultrawide 3440 x 1440`；双屏：`Dual Standard Definition`、`Dual 3840 x 1080`、`Dual 5120 x 1440`、`Dual 7680 x 2160`；三屏：`Triple Standard Definition`、`Triple 4096 x 768`、`Triple 5760 x 1080`、`Triple 7680 x 1440`、`Triple 11520 x 2160`；纵向：`Portrait Standard Definition`、`Portrait 720 x 1280`、`Portrait 1080 x 1920`、`Portrait 1440 x 2560`、`Portrait 2160 x 3840`；其他：`Other resolution`、`Dynamic resolution` |
| 排序 `sort`（UI 名/值/天数窗） | 今年热门 3/365、本月热门 3/30、本周热门 3/7、今日热门 3/1、最新发布 1/365、评分最高 0/365、投票最多 10/365、订阅最多 12/365、最相关 11/365；快捷条只有 3/1/0/12 |

### 2.2 效果设置（`EffectOptions.normalize` 是唯一写入口，`WallpaperEffects` 只读它）
默认值：`zoom 1.12`、`strength .28`、`smooth .18`、`touchStrength .3`、`speed 1`、`brightness 1`、`saturation 1`、`fps 120`、`fallbackPages 3`、`contrast 1`、`hue 0`、`backgroundColor "#000000"`、`color "#a9efd5"`、`particleCount 24`、`layerDepth 1`、`x/y 0`、`rotation 0`、`frameRateVersion 2`。
布尔（缺省 **false**）：`gyro`、`touch`、`ripple`、`particles`、`pan`、`reverseX`、`reverseY`、`flip`；缺省 **true**：`showColorOptions`。
钳位（clamp，非有限值取 min）：`zoom [1,2.5]`、`strength [0,1]`、`smooth [.03,1]`、`touchStrength [0,1]`、`speed [.25,2]`、`brightness [.2,1.8]`、`saturation [0,2]`、`contrast [0,2]`、`hue [-180,180]`、`x/y [-.5,.5]`、`rotation [-15,15]`、`particleCount [4,100]`、`layerDepth [0,2]`、`fps [15,120]`、`fallbackPages [1,12]`、`xraySize [.01,1]`。
其它：`alignment` ∈ {cover,fill,free} 否则 `cover`；`pageMode` 只认 `manual`；`motionMode` 缺省按 `pan`/`gyro` 推断（scroll/device/disabled），非法值归 `disabled`；`backgroundColor`/`color` 必须匹配 `#[0-9a-fA-F]{6}`；`xray` 仅在键存在时写入（默认 true）。
`user.*` 作者开关：键长 ≤96、值 ∈ {bool, 有限数, ≤64 字符字符串}，最多保留 64 个，原样保存。
逐层：`depthN` ∈ [-2,2]、`opacityN` ∈ [0,1]、`layerXN`/`layerYN` ∈ [-2,2]，N=0..31。
`EffectOptions.video(source)`：`zoom`（source 为 null 时=1）、`pan=motionMode=="scroll"`、`gyro=motionMode=="device"`、`touch/ripple/particles/reverseX/reverseY=false`、`rotation=0`。
`WallpaperEffects` 运行时状态：`offset=.5`、`touchX/touchY=.5`、`pointerX/pointerY=.5`、`gx/gy`(陀螺仪)、`sx/sy`(平滑后)、`tx/ty`(拖动)、`down`、`everTouched`；指针事件最多 64 条，`action 0=down/1=up/2=move`，点击判定 = 按下 <400 ms 且位移 <0.03（归一化）。`ColorFilter` 由 `brightness/contrast/saturation/hue` 组成 5×4 矩阵。
`EffectMotion`：`approach(cur,target,dt,smooth)` 用 `1-exp(-clamp(dt,0,.2)/max(.015,smooth))`；`compose` 中 `margin = fit?0:(1-1/zoom)*.48`，输出 clamp 在 `[-margin,margin]`，`rotation` clamp 到 ±15。

### 2.3 其它结构上限
`WorkshopQuery`：`text` 原始长度 ≤200（trim 后为空则不下发 search_text）、`days 1..365`、`page ≥1`、`sort ∈ {0,1,3,10,11,12}`、`required+excluded ≤100`、二者交集必须为空、标签值非空且 ≤200。
`ContentArchive`：条目 ≤20000；magic 长度 8..32 且匹配 `PKG[VM][0-9]{4}`；单块解压 ≤32 MiB；路径必须相对、无 `:`、无 `.`/`..`/空段（`\` 归一成 `/`）；同名条目仅当内容逐字节相同才允许。
`WallpaperContent.Scene`：宽高 1..16384；图层 ≤4096（自有格式）/32（WE 原格式）；单层特效 ≤24；帧表 ≤1024 且时长 ∈ (0,60]；解码像素预算 `SceneBudget` = 基准 16 MP（低内存或 <3 GB 设备 8 MP），上限 40 MP，取 `totalMem/60/4`。
文本类只读预算：`project.json`/场景 JSON ≤2 MiB、`scripts.json` ≤16 MiB、粒子 ≤8 MiB、骨骼 ≤64 MiB、图层图 ≤32 MiB、字体 ≤`SceneText.MAX_FONT_BYTES`。
作者条件 `when`：`[[属性名, 期望值或 null], …]` 必须全部成立；`null` 表示「开关为真」（`truthy`），否则字符串严格相等；属性缺值视为通过（`PropertyCondition` 语法不可读也返回 true，宁可显示不隐藏）。

## 3 下载流程

### 3.1 状态机
`create()` 建记录 → `queued` →（服务被拉起）`preparing` → `downloading` → `saving` → `saved`。
停止：`request(PAUSE)` 直接写 `pausing`+message「正在暂停…」；`request(CANCEL)` 写 `canceling`+「正在取消并清理…」；worker 退出后 `paused`（`已暂停，可继续下载`，清 error）或 `discard()` 删记录与文件。
失败：写 `error`（非停止路径保留异常文案）；`SceneDownload.Rejected` 额外清空 workspace、`.partial`、`originals/<id>.pkg`。
终态保护：任何路径发现 `state=="saved"` 立即返回；已保存的视频永不被迟到的取消删除。

### 3.2 断点续传（核心算法，必须逐字复刻）
1. **单文件**：目标文件就是 `transfers/<id>.partial`，用 `RandomAccessFile` 随机写。按 manifest 的 chunk 升序遍历；若当前文件长度 ≥ `chunk.offset+chunk.len`，读出该段算 **Adler32** 与 `chunk.checksum` 比对，相同则跳过（不重下）；不同/长度不足则拉取该 chunk 并 `seek(offset)` 覆盖写。
2. 全部 chunk 之后 `setLength(totalSize)` + `fd.sync()`，再对整文件算 **SHA-1** 与 `file.fileHash`（必须 20 字节）比对；不符**删除** `.partial` 并报「资源完整性校验失败，临时文件已清理，请重试。」——绝不把未校验文件发布成 `videos/<id>.video`。
3. **场景包**：每个依赖文件下到 `workspace/<sha1(name)>-<sha1(fileHash)>.part`（名字由作者不可控内容哈希而来，故作者路径永远不会变成本地路径）；`project.json` 不重下，直接用已下载的临时 project 做 `size+SHA-1` 校验。`remaining = Σ max(0, total - part.length)`。全部就绪后以 **store（level 0）** 打包成 `original.bundle`（条目名=清单名，首条为 `project.json`）。
4. 续传粒度 = chunk（未压缩 ≤16 MiB、压缩 ≤20 MiB），不做 HTTP Range；中断后重跑同一函数即可从 `.part`/`.partial` 继续。
5. `promote(source,target,size,sha1)`：目标已存在→校验后删源；否则校验源→`Files.move`→再校验目标。**先在记录里写好 `sha1/size/storage/uri`，再 promote**，因此"move 完但记录没提交"可由启动时的 `saving+private` 恢复路径补完。
6. 在线播放用的是 `WorkshopRangeReader`：按 chunk 二分定位、每块经 Adler32+SHA-1 双校验、内存 LRU 上限 32 MiB、单次 `readAt` ≤1 MiB、校失败的块不入缓存可重取、`close()` 立刻打断在途读取。

### 3.3 并发与取消
- `DownloadTasks`：**单线程串行**（core=1），`ConcurrentHashMap<id,Task>` 保证同 id 不会跑两次；`submit` 重复返回 false；`finished` 用 `AtomicBoolean` 保证**恰好一次**。
- `request(Stop)`：`stop` 取序号更大者；先跑已注册的 transport 取消（HTTP 层），再 `interrupt()` worker；队列中未开始的任务直接从队列移除并立即 complete（不会先跑一遍）。
- worker 侧检查点：`token.check()` 在每步前后、每个 chunk、每次文件读写循环、每次 zip 条目；`cancelRequested` 每次读记录时也参与取消判定；捕获后 `Thread.interrupted()` 清标志，避免污染下一次（恢复）任务。
- 服务：`enqueued` 集合去重；`pending` 计数归零才 `stopSelfResult`；`onTimeout/onDestroy` 置 `timedOut` 并 `tasks.close()`（把所有在跑任务按 PAUSE 停下），因此超时=暂停、可续传。
- 进度回调节流：≥500 ms 或 `done>=total` 才写盘+发通知；通知进度用 0..1000 定点。

### 3.4 失败重试
- **不做整任务自动重试**：`error` 需用户点「重试下载」，重试=清 `cancelRequested/discardRequested` 后重新入队，从 `.part` 续传。
- chunk 级：`for attempt < min(6, servers*2)`，服务器下标 `(lastServer+attempt) % n` 轮转，成功即记住该节点；服务端要求 token 时清掉该节点 token、重新取 `CDNAuthToken` 后对同节点再试一次。
- 清单级：遍历全部候选节点（`CDN`/`SteamCache`，要求 https 支持且 host 非空），全失败才报错并聚合每个节点的失败原因。
- 网络错误恢复是另一套：登录/连接用 3s/10s/30s/60s 退避，且仅在 App 有可见 Activity 时重试（下载服务与 UI 共享同一次会话恢复）。

### 3.5 磁盘配额与真实数值
| 项 | 数值 |
|---|---|
| 场景包 `PACKAGE_LIMIT` | 2 GiB（单文件与聚合都受限，逐文件累加不得超） |
| 视频 `VIDEO_LIMIT` | 128 GiB（源码即 `128L*1024*1024*1024`，等同不限制，但预算检查仍生效） |
| 下载前空间检查 | `usableSpace < remaining + (bundle ? 2*total : 0) + 128 MiB` → 报「手机剩余空间不足，无法下载并解析壁纸资源。」 |
| 固定壁纸副本 | 需要额外 `size + 32 MiB`；旧版本迁移需要 `size + 32 MiB` |
| 预览图 | 单张 ≤20 MiB；显示时按 `min(1, 720/max(w,h))` 缩放；字节 LRU 12 MiB / 解码 LRU 32 MiB / 3 个工作线程 |
| 查询缓存 | 16 页、5 分钟过期；首屏快照文件 ≤8 MiB |
| 场景内存 | 解码像素 8–40 MP（见 2.3）；TEX 单 mip ≤8 MP 且 ≤32 MiB |

## 4 查询与筛选

### 4.1 `QueryFiles` 请求拼装（`WorkshopQuery.request()`）
固定字段：`appid=creator_appid=431960`、`numperpage=30`、`filetype=0`、`language=6`、`match_all_tags=true`、`return_details/tags/votedata/short_description/previews=true`、`strip_description_bbcode=true`。
`query_type`：`sort` 经枚举翻译 `10→11`、`11→12`、`12→9`，其余原样（ISteamUGC 与 PublishedFile 的枚举在 8 之后不一致，**不可省略这一步**）。
`days`：来自排序窗口；`page` 原样下发（不做 1000 页上限）。
`search_text`：trim 后非空才写；`exact && !含引号` 时包成 `"..."`。
`requiredtags` = required；`excludedtags` = `pcFilters ? WeFilters.wireExcluded(query) : excluded`。
时间窗：`from`/`to` 为 `YYYY-MM-DD`，按 **Asia/Shanghai** 当日 00:00 转 epoch 秒；`start = from? day(from) : 0`，`end = to? day(to)+86399 : now`；要求 `start<=end` 且都落在 `[0, 0xffffffff]`（含端点，故 21 天窗口 = `21*86400-1` 秒）。
校验顺序：page/days/text 长度 → sort 合法性 → 标签交集为空 → 标签数 ≤100 → 日期。
直接打开单品：`itemId(text)` 命中（纯 6–12 位数字，或含 `filedetails`）时**跳过搜索**，只取该作品、`total=1`；正则 `(?:filedetails/?\?(?:[^\s]*&)?id=|^)(\d{6,12})(?:\D|$)`。
结果页过滤：`item.result==1 && item.consumer_appid==431960 && acceptsTitle(title)`；`acceptsTitle` 仅在 `titleOnly && text 非空` 时按小写包含（去掉引号）过滤。

### 4.2 筛选持久化（`filters`，java `Properties` 文本）
键：`version=2`、`pcFilters`、`text`、`sort`、`days`、`exact`、`titleOnly`、`from`、`to`、`required.count`+`required.i`、`excluded.count`+`excluded.i`（`i` 从 0 递增，保持 LinkedHashSet 顺序）。
格式细节：`Properties.store` 用 ISO-8859-1 输出、中文与换行写成 `\uXXXX`/`\n` 转义、首行是 `#时间戳` 注释——所以 `cacheKey()` 必须**丢掉以 `#` 开头的行**、其余按行排序后再拼 `"\npage="+page`（同一条件不同时间戳得到同一 key）。
默认筛选 `WeFilters.defaults()`：`pcFilters=true`，`excluded = {Questionable, Mature, Unspecified}`。
勾选语义（PC 版是「取消勾选=排除」，勾上不产生 required）：`check(q,key,on)` 置 `pcFilters=true`、从 required 移除 key、按 on 决定是否加入 excluded；`checked()` = 不在 excluded。
线上归一 `wireExcluded()`：对 TYPES/CATEGORIES/RATINGS/ALL_RESOLUTIONS/GENRES 任一组**全部被排除**时，整组从 excluded 移除（GENRES 例外：移除后补回 `Unspecified`），因此"全不选"不会变成空结果；分辨率组被清空同理。
旧版迁移 `migrate()`：已 `pcFilters` 直接返回；否则别名归一 → `required` 里的 `Portrait` 展开为「排除所有非 Portrait 分辨率」→ 逐组把 required 的单选值转成「组内未选者全排除」→ `pcFilters=true`；迁移后 required 必须为空。
`saveFilters()` 存的是**已应用设置**（不含 page）；`fromSettings` 恢复后 `page=1`，且编辑恢复对象不得影响已存字符串（必须深拷贝）。

### 4.3 分页终止
`PAGE_SIZE=30`；`WorkshopPages.count(total)`：`total==0 → 1`，否则 `ceil(total/30)` 并 clamp 到 `Int32.max`（源码按无符号 total 算，`0xffffffff → 143165577`）。
跳页 `target(input,total)`：仅接受 `[0-9]+`、`1..pages`，否则抛「请输入 1–N 范围内的整数页码。」。
连续流：`items[]` 收集 `firstPage..displayed.page`，按 `publishedfileid` 去重；`append` 后若 `page < count(total)` 预取下一页（`pending` 集合去重、失败静默）；`page == count(total)` 即停止，翻页器在 `pages<=1 || items 为空` 时隐藏。翻页器只按"服务端 total"算页数，**本地 titleOnly 过滤掉再多项也不改页数**。

## 5 场景内容的归档与裁剪

- **判定**：文件头 `0x504b0304`（ZIP）或偏移 4..8 为 `PKGM`/`PKGV` → `scene`；否则尝试图像解码，动图 `animated`，失败 → `video`。归档预览（preview.*）永不算场景内容。
- **归一化** `WallpaperPackage.normalize`：最多 4 层嵌套包展平（内层包容器条目被丢弃，只保留其内容；松散依赖保留）；总预算 2 GiB；输出 ZIP 用 **store**（不压缩）。首层已含 `wallpaper-mobile.json` 时立即停止下钻，条目原样重新打包。
- **准入门 `SceneDownload.prepare`**：normalize → 分支
  - 已含 `wallpaper-mobile.json`：视为本工程运行时格式，直接读 `effects` 默认值与 `properties`。
  - WE 原包且适配可用：`SceneAdapter.inspect/write` 生成**新的运行时包**，`adapted=true`，`report=analysis.describe()`。
  - WE 原包不可适配但存在全屏视频纹理：只抽取该 MP4（`Mp4Out` 按 `TexturePixels.mp4Range` 流式截取，必须写满 `to-from` 字节且偏移 4..7 为 `ftyp`）转存为 `video`，`adapted=true`，报告固定文案「这个场景的画面是一段全屏视频，已作为视频壁纸保存。场景脚本（如点击切换画面）不会执行。」。
  - 仍不可用 → 抛 `Rejected`，前缀「无法转为手机壁纸：」+ 原因。
  - `image`/`animated`：以 512 边解码一次确认可解，才算通过。
- **保留**：`wallpaper-mobile.json`（`format:"WallpaperMobileScene/1"`、`width/height`、`layers[]`、可选 `effects/camera/bloom/properties/scripts`）、`layers/N.png`（PNG 100）、`layers/xray-N.png`、`effects/*.json`、`scripts.json`、字体文件。原始包另存 `originals/<id>.pkg`（`keepOriginal` 先写 `.tmp` 再 rename），供后台重转。
- **运行时场景格式（移植必须逐字段对齐）**：根 `format`、`width`(1080)、`height`(2400)、`adapted`、`adaptation`、`effects`(=归一化 options)、`properties`{name:{type,value,label,options}}、`scripts`(包内路径)、`camera.shake{speed 3, amplitude .5(钳 0..10), roughness 1}`、`bloom{enabled, strength 2, threshold .65, tint[3], *Property}`、`layers[]`。
- **图层字段**：`file`、`name`、`x/y`、`width/height`、`rotation`、`depth`(1, 钳 ±2)、`opacity`(1, 钳 0..1)、`frames[[u0,v0,u1,v1,seconds]]`、`effectsFile`、`blend`(0..32)、`additive`、`compose`、`fullscreen`、`bounded`、`source`、`group`、`objectId`、`visible`、`base[x,y]`、`frame[5]`、`when`、`chain[[[x,y,sx,sy,rad],[binding…]]]`、`tint[3]`+`tintProperty`、`textureProperty`、`alphaProperty`、`xrayFile`+`xraySize`(.3, 钳 .01..1)、`textLayer`+`fontFile`/`fontName`、`videoFile`+`videoHeader`、`particlesFile`、`puppet`+`puppetSize`+`tracks`、`attach{layer,name,x,y,angle}`。自有格式仍会因 `hasRuntime` 命中 `script`/`user`/非空 `effects` 数组而整包拒绝（避免"看起来能跑"的假兼容）；其余未知键忽略。
- **丢弃**：作者 `project.json`/`scene.pkg`/原 `scene.json` 不入运行时包；音频（音频响应整体不支持）、3D 模型、旋转帧（`wy/hx` >0.01 直接拒绝）、非 `genericimage2` 着色器、多通道材质、未知网格、未被引用的隐藏层、超出预算的 mip、脚本无法解释的属性绑定（使用作者默认值）。
- **转换说明文案来源**：`SceneAdapter.Report.describe()` —— 逐项累加「原作：N 个对象，图片…」「实际解码可保留：…」「为在本机内存内保留全部图层，图片清晰度按比例降低到原来的 N%。」「保留作者特效：…」「未能保留的特效：…（原因）」「跳过 N 层：…」「适配版不保留音频响应和 3D 模型。…」等固定句式；引擎素材缺失时追加「未下载 Wallpaper Engine 素材：…」。重转成功写「已用新版转换器更新」；`adaptationReport` 为空则库内不显示「查看转换说明」。
- 每次转换前后都过 `guard.check()`（用户暂停即中断，草稿文件全删、`target` 不得残留）；`normalized`/`converted` 临时文件在 `finally` 删除。

## 6 移植注意

**可纯 Swift 直接照搬**（无 Android 依赖，建议先做并加同样单测）：`WorkshopQuery`（含日期→epoch、枚举翻译、校验顺序）、`WeFilters`（税则与 wire 归一）、`PropertyCondition`（递归下降求值器，未知语法返回 true）、`WorkshopPages`、`FavoriteIndex`、`PreviewFormat`、`QueryCache`、`EffectMotion`、`EffectOptions` 的钳位表、`WallpaperScopes`、`WallpaperStore` 的快照/激活/清理规则、`WallpaperFiles`（随机 UUID 副本 + 保留集合清理）、`VideoFiles`（verify/promote/importCopy 三步事务）、`ContentArchive`（PKGM/PKGV 小端目录 + LZ4 块解码 + 路径校验）、`TexturePixels`（TEX 头/mip/帧表/DXT1/3/5）、`WorkshopAssets.plan/part/remaining`、`DownloadTasks`（单线程串行 + token 语义，用 `OperationQueue(maxConcurrent=1)` 或 actor 复刻；取消要用协作式检查点而非 `Task.cancel` 一处）。
**需要 iOS 等价物**：`MediaMetadataRetriever`/`MediaExtractor`/`MediaCodecList`（探测轨道、可解码性、首帧、旋转）→ `AVURLAsset` + `AVAssetTrack` + `AVAssetImageGenerator`（`requestedTimeToleranceBefore/After = .zero`，`maximumSize` 128×128），旋转读 `preferredTransform`；`Bitmap/BitmapFactory/ImageDecoder`（含动图）→ `ImageIO`（`CGImageSourceCreateWithURL`，`CGImageSourceGetCount>1` 判动图）+ `CGImageDestination`（PNG 无损）；`Canvas`+`ColorMatrixColorFilter`+`Typeface`+`TextPaint` → `CGContext`/`CIFilter`/`CTFont`；`WallpaperManager`/`WallpaperService`/`MediaStore`/`ContentResolver`/前台服务/通知 → **iOS 无对应能力**，壁纸激活与「设为壁纸」入口需另行设计（建议只保留库与设置模型，激活层抽象成协议）；`SharedPreferences` → 小 JSON 文件或 `UserDefaults`（`jobs`/`favorites` 本来就是 JSON 字符串，直接落文件更稳）；AndroidKeyStore AES-GCM → Keychain + `CryptoKit.AES.GCM`；`java.util.Properties` → 必须自己实现同样的 ISO-8859-1 + `\uXXXX` 转义（否则旧存档读不回来），或读旧格式、写新 JSON 并保留一次性迁移。
**必须逐字保留的行为**：`.partial` 的 chunk 级 Adler32 跳过 + 整文件 SHA-1 才发布；`promote` 的双向校验与"先写记录后 move"；锁屏永不 `pan`；`activeLock` 的显式空值优先于旧 `active` 回退；`wireExcluded` 的整组清除与 `Unspecified` 补偿；`count()` 对 0/total 的边界；`sort` 的 10→11/11→12/12→9 翻译；所有引号内中文文案。
**易错点**：Java `long` 的 64 位无符号 ID 用 `UInt64`；`optString` 语义（缺失/`null` 都返回默认值，不可用可选链直接映射）；JSON 写入顺序无关但 `effects` 必须是"归一化后的完整对象"（缺键会被下游当默认值）；`kind` 在非打包下载时可能是 `animated`（库分类只判 `=="video"`，其余全归「图片与场景」）；`download` 失败必须真的删除 `.partial`，否则下次续传会拿脏数据去校验。