# 没有 Mac 怎么构建和安装

结论：**不需要 Mac**。有两条可行路线，按推荐顺序：

| 路线 | 花钱 | 能做什么 | 适合 |
| --- | --- | --- | --- |
| **A. GitHub Actions 构建 + Windows 签名** | 免费（公开仓库不限时长） | 编译、跑单测、产出未签名 IPA；Windows 上用 Apple ID 签名装到 iPad | 首选，日常使用 |
| **B. 租云 Mac** | 约 $1/小时起 | 真正的 Xcode（调试、模拟器、改代码） | 需要排查编译/运行问题时 |
| C. iPad 上的 Swift Playgrounds | 免费 | 只能跑纯 Swift 小应用 | 本工程不适用（见 §4） |

---

## 路线 A：GitHub Actions + Windows 签名

整条链路是：**GitHub 的 macOS 机器跑 `xcodebuild` → 下载未签名 `.ipa` → Windows 上用 Sideloadly 用你的 Apple ID 重签 → 装进 iPad**。

### 1. 准备

- 一个 GitHub 账号（免费）
- iPad（iPadOS 17 或更新）+ 数据线
- Windows 上装 **Apple Devices**（微软商店）或 iTunes（Apple 官网版），用于识别设备
- **Sideloadly**（<https://sideloadly.io>，免费）
- 一个 Apple ID。建议用**小号**，不要用你的主账号：免费签名每周有额度限制

### 2. 把代码推成一个仓库

> 重要：**仓库根目录必须就是 `wallpapermobile-ios` 的内容**，因为工作流里的路径是 `Tools/...`、`WallpaperMobile.xcodeproj`。不要多套一层目录。

网页方式（不需要装 git）：

1. GitHub 新建仓库（Public 最省事，Actions 对公开仓库免费不限时长；Private 也可以，但 macOS 分钟数按 10 倍扣）
2. 进入仓库 → **Add file → Upload files** → 把 `wallpapermobile-ios` **里面的所有内容**（`WallpaperMobile/`、`Tools/`、`Docs/`、`.github/`、`README.md` 等）拖进去 → Commit
3. 注意 `.github/workflows/build-ios.yml` 也要在仓库里（浏览器上传隐藏目录不方便的话，用下面命令行方式）

命令行方式（这台机器上 `git` 已经装好了）：

```powershell
cd D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios

# 一条命令完成 init / commit / push（把地址换成你自己的空仓库）
.\Tools\windows\push-to-github.ps1 -RepoUrl https://github.com/<你的账号>/<仓库名>.git
```

如果手动执行：

```powershell
git init
git add .
git commit -m "WallpaperMobile iOS port"
git remote add origin https://github.com/<你的账号>/<仓库名>.git
git branch -M main
git push -u origin main
```

> 注意：`.github` 是隐藏目录，用复制粘贴的方式上传容易漏掉。漏了就**不会**出现 `build-ios` 工作流；
> 上面的脚本会先检查它在不在。

### 3. 跑构建

1. 仓库页面 → **Actions** → 左侧 `build-ios` → 右侧 **Run workflow** → 绿色按钮
2. 三个任务依次跑：`静态检查` → `单元测试` / `构建未签名 IPA`
3. 成功后进入这次运行页面底部 **Artifacts** → 下载 `WallpaperMobile-unsigned`（zip，解压得到 `.ipa` 与 `.sha256`）

构建大约 5–10 分钟。第一次很可能因为 SDK 小版本差异编译失败——见 §5。

### 4. 在 Windows 上签名安装

1. iPad 用数据线连电脑，弹窗点「信任」
2. 打开 **Sideloadly**，把 `.ipa` 拖进 **IPA** 框
3. **Apple ID** 填你的账号（免费账号即可），点 **Start**
   - 会提示输入密码：密码只用于向 Apple 换取签名证书，不经过本项目
   - 有双重认证时，Sideloadly 会让你输入收到的验证码
4. 安装完成后，iPad 上：**设置 → 通用 → VPN与设备管理 → 开发者App** → 选你的 Apple ID → **信任**
5. iPad 上：**设置 → 隐私与安全性 → 开发者模式** → 打开 → 重启 → 确认

然后就能在主屏看到 WallpaperMobile。

### 5. 免费账号的现实限制

| 限制 | 说明 | 应对 |
| --- | --- | --- |
| 证书 7 天过期 | 到期后图标打不开 | 用 **AltStore + AltServer**（Windows 版）自动续签，或每周重跑一次 Sideloadly |
| 最多 3 个自签名 App | 同时装着 | 只留这一个 |
| 每周 10 个 App ID | 反复装同一 App 也计数 | 不要频繁重装 |
| 没有推送 / 部分后台能力 | 与本应用无关（本应用不用推送） | — |
| 不能后台无限下载 | 与本应用设计一致（前台下载） | — |

> 相册写入、实况照片导出、Steam 联网这些都**不受**免费签名影响，能正常用。

### 6. 付费账号（可选，$99/年）

好处：证书 1 年有效，不用每周续签；可以用 TestFlight 分发给别人。

签名方式二选一：

- **仍然用 Windows + Sideloadly**：登录付费账号，签出来的包有效期 1 年
- **让 CI 直接产出已签名 IPA**：把 `.p12` 证书与描述文件放进仓库 Secrets，取消 `.github/workflows/build-ios.yml` 末尾 `signed:` 任务的注释，填 `BUILD_CERTIFICATE_BASE64`、`P12_PASSWORD`、`TEAM_ID`、`PROFILE_NAME`

---

## 路线 B：租一台云 Mac

适合「想真的打开 Xcode 调」的情况，按小时计费：

- MacinCloud（pay-as-you-go，约 $1/小时）
- MacStadium、AWS EC2 `mac2` 实例（更贵，适合长期）

拿到远程桌面后：

```bash
cd wallpapermobile-ios
python3 Tools/generate_project.py
open WallpaperMobile.xcodeproj
```

在 Xcode 里选自己的 Team 就能直接跑到插着的 iPad 上（远程 Mac 需要能访问你的设备，通常用「上传 IPA 再本地签名」更实际）。

---

## 路线 C：iPad 上的 Swift Playgrounds（本工程不适用）

Swift Playgrounds 可以在 iPad 上直接构建运行 App、不需要 Mac，但：

- **不能编译 C 代码**，也就没有 `zstd_single.c` / `LzmaDec.c` → **下载功能无法工作**（Steam 分块必须解压）
- 工程格式是 `.swiftpm` App，不是 `.xcodeproj`
- 后台/相册等能力受限

如果你只是想要「能在 iPad 上浏览工坊、看封面」，可以另做一个「只浏览」的 Playgrounds 版本；需要的话告诉我。

---

## 路线 D：网页版（PWA）

浏览器里也能跑这套协议（WebSocket 二进制帧 + protobuf 在 JS 里可行），但：

- 拿不到 App Store，离线能力弱
- 视频导出/实况照片基本做不了
- 需要另写一套前端

只在「完全不想碰签名」时才值得考虑。

---

## 5. 编译失败了怎么办

第一次构建大概率会有若干错误（这份代码是在没有 Xcode 的机器上写的，见 `Docs/05-validation.md`）。处理流程：

1. 打开失败的 run → 展开 **构建未签名 IPA** → 找 `编译错误摘要` 那一步，那里已经把 `error:` 去重后列出来了
2. 把那段文本贴给我，我按文件逐个改
3. 改完推到 main（或重新 Run workflow），重复

常见错误与自助修法：

| 报错 | 修法 |
| --- | --- |
| `Cannot find 'wm_gunzip' in scope` | 桥接头没生效：确认 `WallpaperMobile/WallpaperMobile-Bridging-Header.h` 存在，Build Settings 里 `SWIFT_OBJC_BRIDGING_HEADER` 指向它 |
| `'zlib.h' file not found` | `OTHER_LDFLAGS` 必须含 `-lz`（工程已设，别删） |
| `Main actor-isolated ... cannot be referenced` | 确认 `SWIFT_STRICT_CONCURRENCY = minimal`（工程已设） |
| `Type 'X' has no member 'y'` | 多半是某处 API 名字写错，贴给我 |
| 链接错误 `Undefined symbols: _wm_*` | `wm_codecs.c`/`wm_gzip.c` 没进 Compile Sources；重新跑 `python3 Tools/generate_project.py` 并提交新的 `project.pbxproj` |

---

## 6. 安全检查清单

- 只从官方地址装工具：Sideloadly（sideloadly.io）、AltStore（altstore.io）、Apple Devices（微软商店）
- 任何要你输入 Apple ID 密码的工具，都只应把密码发给 Apple 的 `idmsa.apple.com`；Sideloadly 是本地签名，不会把密码传给它自己的服务器
- 不要用主 Apple ID 做免费签名；不要安装来路不明的「企业签名」IPA
- 本应用只连 Steam 官方域名，不含统计 SDK；代码可自行审计