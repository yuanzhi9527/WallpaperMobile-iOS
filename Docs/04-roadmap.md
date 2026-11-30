# 路线图

## P1 — 已完成（本仓库）

- Steam CM 客户端：WebSocket 传输、envelope、`CMsgMulti`(gzip)、job 关联、心跳、重连、
  匿名会话、令牌登录、密码 + Steam Guard 登录、统一消息调用。
- 创意工坊：查询（排序/标签/时间窗/分页）、详情、评分与投票、评论、直接打开单品。
- 下载：depot 密钥、清单授权、内容服务器选择、清单解密、chunk 解压（zstd/LZMA/deflate）、
  Adler-32 断点续传、整文件 SHA-1 校验、`.partial` 提升、节点轮转与 token 重取。
- 库与设置：`SavedItem` 状态机、收藏、筛选持久化、`EffectOptions` 全套钳位。
- 界面：发现/筛选/详情/评论/收藏/已保存/播放器/效果面板/账号/设置/关于。
- iPad：两栏 `NavigationSplitView`、有界自适应网格、Stage Manager 折叠、右键菜单、
  壁纸展示模式。
- 导出：视频写相册、实况照片（静帧 + 元数据轨）、静帧。
- 工程化：确定性 `generate_project.py`、图标生成、编解码器抓取脚本、4 组单元测试。

## P1.5 — 待设备验证（第一优先级）

| 任务 | 说明 | 验收 |
| --- | --- | --- |
| 首次编译 | 修掉 SDK 小版本差异导致的编译错误 | 工程可 ⌘B |
| 下载链路实测 | 用拥有 Wallpaper Engine 的账号跑一次完整下载 | 文件 SHA-1 与清单一致、可播放 |
| 实况照片 | 在 iPhone 上导出并设为锁屏 | 长按会动 |
| 解码器 | 用真实 `VSZa` / `VZa` 作品验证 | 无「解码失败」 |
| 网络异常 | 飞行模式切换、CM 断线重连 | 不崩、可重试 |

## P2 — 场景（Scene）支持

目标：把 Android 的 `wallpaper-mobile.json` 运行时场景在 iOS 上渲染出来。

1. **运行时包读取器**（1 天）
   `WallpaperMobileScene/1` zip → 图层模型（`Core/Scene/ScenePackage.swift`）。
2. **最小渲染器**（3–5 天）
   `EAGLContext` + GLES 3.0：只画 `group < 0` 的图片层，camera/zoom/offset，预乘 alpha。
   对应 Android 的 `SceneGpu` 的 draw 路径。
3. **合成层**（3 天）
   `group` FBO 递归、`bounded` 裁剪、`fullscreen` 以当前画面为初值、32 种 blend 的
   `ApplyBlending` 等价实现。
4. **特效链**（3–4 天）
   `effects/*.json` + `we-shader-translator.js`（JavaScriptCore 执行，结果缓存到磁盘）。
   注意：翻译器是 Android 的**构建期**生成物，仓库 HEAD 里没有，需要先用
   `tools/bundle_shader_translator.py` 产出并塞进 bundle。
5. **文字/粒子/骨骼**（3 天）
   `SceneText`、`SceneParticles`、`PuppetModel` 的公式逐条移植。
6. **脚本运行时**（2 天）
   `scene-script-runtime.js` + `wmInit/wmFrame` 契约，不等待、看门狗、失败即停跑。
   
### P2 的前置依赖

- **转换器**：iOS 需要把作者原始的 `scene.pkg` 转成运行时包（PKG 解析、TEX 解码、LZ4、
  scene.json 图重建）。Android 侧是 `SceneAdapter`（约 2000 行 Java），是 P2 里最大的一块，
  建议直接移植 `Core/SceneAdapter.swift`。
- **引擎素材**：作者着色器依赖 Wallpaper Engine 自带 asset（`EngineAssets`），需要用户用
  自己账号下载 depot 431961；P1 未实现，P2 视情况加。

## P3 — 体验补齐

- 评论作者昵称（`Player.GetPlayerLinkDetails`）。
- 在线播放进度条缓存与预取（当前直接 `AVPlayer` 拉流）。
- 下载队列的 `BGProcessingTask` + 本地通知（需评估审核）。
- 多窗口独立导航状态（当前共享 `AppModel`）。
- 动态字体全面适配（当前字号写死，对齐 Android sp）。
- 英文/日文本地化（文案已集中，抽 `Localizable.strings` 即可）。
- 场景作品的「转换说明」页（等 P2 转换器）。

## 明确不做

- 3D 模型层、音频响应（Android 版同样不支持）。
- 网页/应用类作品。
- 任何绕过 Steam 授权的下载路径。
- 越狱设备专属能力。