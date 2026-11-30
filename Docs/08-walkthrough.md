# 从零到 iPad 上跑起来：逐步操作手册

面向**没有 Mac、没有开发者账号、第一次做 iOS 签名**的人。每一步都给出「点哪里 / 输入什么 / 看到什么算成功」。

> **当前进度**：阶段 0–3 已完成（代码已推送、CI 构建成功、41 个测试通过、IPA 已发布）。
> **你现在只需要做阶段 4 → 5 → 6**，约 30 分钟。

- 需要准备：Windows 电脑、iPad（iPadOS 17+）、数据线、一个 Apple ID（建议小号）
- 全程不花钱
- 卡住时对照 [阶段 9 故障排查](#阶段-9--故障排查)

**成品 IPA**：<https://github.com/yuanzhi9527/WallpaperMobile-iOS/releases/tag/latest>
（`WallpaperMobile-unsigned.ipa`，1.42 MB，sha256 `58447111…2e421`）

---

## 阶段 0 · 先确认三件事（已完成 ✅）

在 PowerShell 里跑（本机已经满足，留作换机时检查）：

```powershell
git --version                 # 需要 2.x
python --version              # CI 用不到本地 Python，但工程脚本需要 3.9+
Test-Path "D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios\WallpaperMobile.xcodeproj\project.pbxproj"
```

三个都要有输出 / 返回 True。缺 `git` 就装 <https://git-scm.com/download/win>。

**iPad 侧先打开开发者模式**（很多人卡在这，先开省事）：

1. 设置 → 隐私与安全性 → 滑到底 → **开发者模式** → 打开
2. 系统要求重启 → 重启后解锁 → 弹窗点「打开」

> 免费账号也能开开发者模式，不需要付费。

---

## 阶段 1 · 在 GitHub 建一个空仓库（3 分钟）

1. 浏览器打开 <https://github.com/new>
2. **Repository name**：`wallpapermobile-ios`
3. **Description**：随便，比如 `WallpaperMobile iOS port`
4. 可见性选 **Public**
   - 为什么不用 Private：公开仓库的 macOS 构建**完全免费不限时**；私有仓库按 10 倍扣免费额度（每月 2000 分钟 ≈ 20 次 macOS 构建）
   - 代码本来就要以 MIT 发布，公开没有额外风险；唯一注意：不要往里塞你的 Apple ID 或密码
5. **不要**勾选 "Add a README file"、不要选 .gitignore、不要选 license（本地已经有了，勾了会冲突）
6. 点绿色 **Create repository**
7. 建好后页面会显示一段 `git remote add origin https://github.com/你的账号/wallpapermobile-ios.git`，**复制这行里的地址**备用

---

## 阶段 2 · 把工程推上去（已完成 ✅）

> 这一阶段**已经做完了**：代码已推到
> <https://github.com/yuanzhi9527/WallpaperMobile-iOS>，`main` 分支上是最新版本。
> 如果你只是想装 App，可以直接跳到 **阶段 4（装工具）**，
> IPA 在 <https://github.com/yuanzhi9527/WallpaperMobile-iOS/releases/tag/latest>。
>
> 下面保留原始步骤，供你换机或重建仓库时参考。

工程目录里已经初始化好 git 并做过提交（`git log --oneline` 可看到）。你只需要接上远端并推送。

```powershell
cd D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios

# 把地址换成阶段 1 复制的那条（注意是 .git 结尾）
git remote add origin https://github.com/你的账号/wallpapermobile-ios.git
git branch -M main
git push -u origin main
```

推送时第一次会弹 **Git Credential Manager** 窗口：

1. 选 **Sign in with your browser**
2. 浏览器里登录 GitHub → 点 **Authorize**
3. 回到 PowerShell，看到 `branch 'main' set up to track 'origin/main'` 即成功

**成功标志**：刷新仓库页面，能看到 `WallpaperMobile/`、`Tools/`、`WallpaperMobile.xcodeproj` 等目录。

> 检查 `.github` 有没有上去（隐藏目录最容易漏）：
> 仓库页面点进 `.github/workflows/build-ios.yml` 能不能打开。打不开就补：
> ```powershell
> git add -A
> git commit -m "add workflow"
> git push
> ```

---

## 阶段 3 · 取成品 IPA（已完成 ✅ 无需操作）

> **构建已经跑通了**：Xcode 26.3、`BUILD SUCCEEDED`、41 个单元测试全绿。
> 直接打开 <https://github.com/yuanzhi9527/WallpaperMobile-iOS/releases/tag/latest>
> 下载 `WallpaperMobile-unsigned.ipa` 即可，跳到 **阶段 4**。

原始流程（以后你自己触发构建时用）：

1. 仓库页面顶部标签栏点 **Actions**
2. 左侧列表点 **build-ios**（首次需要点 **I understand my workflows, go ahead and enable them**）
3. 右侧 **Run workflow** → 保持 `main` → 绿色按钮
4. 等运行结束，底部 **Artifacts** 或 **Releases** 里都能拿到 IPA

你会看到四个阶段：

```
静态检查 (ubuntu) → 构建未签名 IPA (macos-15) → 单元测试 (macos-15) → 提交构建日志
```

- **静态检查** 约 30 秒
- **构建** 约 3–5 分钟（首次要预热，之后有缓存更快）
- **单元测试** 约 2 分钟
- 失败时日志会自动提交到仓库的 `ci-logs/errors.md`，**不登录也能看**

### 3.1 如果构建失败

打开仓库里的 [`ci-logs/errors.md`](https://github.com/yuanzhi9527/WallpaperMobile-iOS/blob/main/ci-logs/errors.md)，
它已经把错误分成四段：

1. **编译错误（error:）** — Swift/C 编译失败
2. **链接错误（Undefined symbols / ld:）** — 符号缺失、库没链上
3. **上下文** — 最后一个失败任务的记录
4. 完整日志在 `ci-logs/build.log`

把对应段贴给我即可。

改完后：

```powershell
git add -A
git commit -m "fix compile errors"
git push
```

push 会自动触发新的构建，不用再点 Run workflow。

### 3.2 构建成功后产物在哪

两条路都能拿到**同一个文件**：

| 位置 | 说明 |
| --- | --- |
| **Releases › latest** | `WallpaperMobile-unsigned.ipa` + `.sha256`，**无需登录**即可下载，永远指向最新成功构建 |
| 那次 run 页面底部 **Artifacts** | `WallpaperMobile-unsigned`（zip），需要登录 |

---

## 阶段 4 · Windows 上装工具（10 分钟，只需一次）

### 4.1 Apple Devices（让 Windows 认识 iPad）

1. 打开 **Microsoft Store**，搜索 **Apple Devices**
2. 点 **获取 / 安装**（约 200 MB）
3. 装完打开，用数据线连 iPad，App 里能看到你的设备名称即成功
4. 首次连接 iPad 会弹「要信任此电脑吗」→ 点 **信任** → 输入 iPad 密码

> 如果 Microsoft Store 装不上，改用 iTunes（**必须是 Apple 官网下载的版本**，不要用微软商店的 iTunes 精简版）。

### 4.2 Sideloadly（签名 + 安装）

1. 打开 <https://sideloadly.io>
2. 下载 **Windows** 版（文件名类似 `sideloadly_windows_x64.exe`）
3. 双击安装，一路下一步
4. 打开后如果提示缺少 **iTunes / Apple Devices**，说明 4.1 没装好，回去重装

### 4.3（强烈建议）AltStore 用于自动续签

免费签名 **7 天过期**，过期后 App 打不开。手动每周重签很烦，AltStore 可以自动续：

1. 打开 <https://altstore.io> → 下载 **AltServer for Windows**
2. 安装后在系统托盘（右下角）找到 AltServer 图标 → 右键 → **Install AltStore** → 选你的 iPad
3. 输入 Apple ID 和密码 → AltStore 会装到 iPad 上
4. iPad 上：设置 → 通用 → VPN与设备管理 → 信任
5. 之后把 AltStore 和 WallpaperMobile 一起用 AltStore 的「刷新」保持签名有效

> 也可以先跳过 AltStore，用满 7 天再说。

---

## 阶段 5 · 签名安装到 iPad（5 分钟）

1. iPad 用数据线连着电脑（阶段 4.1 已确认能识别）
2. 打开 **Sideloadly**，界面大致是：

```
 IPA:      [ 拖入 .ipa 文件 ]        ← 把 WallpaperMobile-unsigned.ipa 拖这里
 Apple ID: [ 你的@邮箱 ]              ← 小号
 Password: [ 你的密码 ]               ← 只发往 Apple
 Device:   [ 下拉选你的 iPad ]
 [ Start ]
```

3. **IPA** 框：把解压出来的 `.ipa` 拖进去（或点右侧文件夹图标选）
4. **Apple ID**：填小号邮箱
5. **Password**：填密码
6. **Device**：下拉里应该能看到你的 iPad 名称；看不到说明阶段 4.1 有问题
7. 点 **Start**
8. 进度条会依次显示：`Sending payload...` → `Signing...` → `Installing...` → `Done`
9. 如果账号开了双重认证，Sideloadly 会弹输入框要 **6 位验证码**（手机上会收到，或从「设置 → Apple ID → 双重认证」获取）

**成功标志**：iPad 主屏出现 **WallpaperMobile** 图标（深色底 + 薄荷绿播放键）。

### 5.1 第一次打开前的两件事

1. iPad：设置 → 通用 → **VPN与设备管理** → 在「开发者 App」下点你的 Apple ID → **信任 "你的 Apple ID"** → 信任
2. iPad：设置 → 隐私与安全性 → **开发者模式** → 确认已打开（阶段 0 做过；如果提示"需要重启"，重启一次）

> 图标是灰色的、点开闪退，99% 是这两步没做。

---

## 阶段 6 · 首次运行验收（10 分钟）

按这个顺序验证，每步都有明确的成功标志：

| # | 操作 | 成功标志 | 失败看哪 |
| --- | --- | --- | --- |
| 1 | 打开 App | 深色界面，看到「发现」标题 + 右上角账号胶囊 | 闪退 → 回阶段 5.1 |
| 2 | 等 3–10 秒 | 出现「共 3,296,xxx 个作品」+ 封面网格 | 一直「连接中…」→ [9.1](#91-app-一直连接中无法连接-steam) |
| 3 | 点右上角胶囊 → 「登录 Steam」 | 弹出登录表单 | — |
| 4 | 输入账号密码 → 登录 | 若开了 Guard，会进验证码/设备确认页 | 9.3 |
| 5 | 搜索一个作品 → 点开详情 | 封面、评分、标签、描述、评论按钮都在 | — |
| 6 | 点「下载」 | 「已保存」页顶部出现下载任务，进度条在走 | 9.4 |
| 7 | 下载完成 → 单击卡片 | 全屏播放器，视频循环播放 | — |
| 8 | 长按卡片 → 设为壁纸 | 进入设置页，选「视频壁纸」→ 导出 | 9.5 |
| 9 | 打开「照片」App | 看到导出的视频（或实况照片） | — |
| 10 | iPad 横屏 / 分屏 | 左侧出现侧栏（发现/收藏/已保存） | — |

**关于第 2 步**：浏览不需要登录（匿名会话），这步能过就说明 Steam 协议层没问题。

**关于第 8–9 步**：iOS 不允许第三方 App 设置壁纸，所以「设为壁纸」= 导出成片到相册，然后手动：
设置 → 墙纸 → 添加新墙纸 → 照片 → 选那个视频/实况照片。

---

## 阶段 7 · iPad 专属玩法：壁纸展示模式

这是 iOS 上最接近「动态壁纸」的体验：

1. App 左侧栏（或「已保存」）→ **壁纸展示**
2. 选一个已下载的视频 → 全屏循环播放，屏幕不熄灭
3. 点屏幕出控制条：上一个 / 下一个 / 退出
4. 想锁死成"壁纸屏"：设置 → 辅助功能 → **引导式访问** → 打开；在展示模式里连按三次侧边键 → 开始

---

## 阶段 8 · 每周续签（免费账号必做）

签名 7 天后过期，表现为**图标还在但点开闪退**。

**方案 A：手动重签（1 分钟）**

Sideloadly 里重新点一次 **Start**（IPA 和账号都还在），不用删旧 App。

**方案 B：AltStore 自动（推荐）**

1. 电脑上保持 AltServer 运行，iPad 和电脑在**同一个 Wi-Fi**
2. iPad 打开 AltStore → **My Apps** → 对 WallpaperMobile 点 **Refresh**
3. AltServer 也可以设置开机自启，每 7 天自动刷新

**方案 C：升级到付费账号（$99/年）**

- 证书 1 年有效，完全不用管
- 还能用 TestFlight 发给别人
- 买了之后 Sideloadly 里照样签名，只是有效期变成 1 年

---

## 阶段 9 · 故障排查

### 9.1 App 一直「连接中…」/「无法连接 Steam」

Steam 的 CM 节点（`cmp1-hkg1.steamserver.net:443` 等）需要能直连。

1. 先在 iPad 的 Safari 打开 <https://steamcommunity.com> —— 打不开就是网络问题
2. 换 Wi-Fi / 开热点试
3. 代理需要**全局**（或至少放行 `*.steamserver.net`、`*.steamcontent.com`、`steamcommunity.com`、`images.steamusercontent.com`）
4. 仍然不行：在电脑上跑一次协议自检，确认是网络还是代码问题
   ```powershell
   cd D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios
   python Tools\probe\steam_client_ref.py cmp1-hkg1.steamserver.net
   ```
   电脑能通、iPad 不通 = iPad 网络问题；两边都不通 = 网络封锁，换网络。

### 9.2 构建报 `bad interpreter: /usr/bin/env: 'bash\r'`

CRLF 换行问题。工程里有 `.gitattributes` 强制 LF，如果你是在别的机器上重新 init 的，执行：

```powershell
git add --renormalize .
git commit -m "normalize line endings"
git push
```

### 9.3 登录报「Steam 登录失败 / 验证失败」

| 提示 | 原因 | 处理 |
| --- | --- | --- |
| 账号或密码不正确 | 密码错 / 需要邮箱验证 | 先去 Steam 官网登录一次，完成邮箱验证 |
| 上一个验证码不正确 | 验证码输错或已过期 | 重新输，或在 Steam App 里点确认 |
| 没有访问权限 | 账号没有 Wallpaper Engine | 这个是下载权限，浏览仍可用 |

### 9.4 下载报错

| 提示 | 原因 | 处理 |
| --- | --- | --- |
| Steam 未授予下载权限 | 账号没买 Wallpaper Engine | 换有该游戏（或共享库）的账号 |
| 没有可用的 HTTPS 内容服务器 | 网络限制 CDN | 换网络重试 |
| 资源块解码失败 | 该作品用了未支持的压缩 | 把作品 ID 贴给我，我加解码分支 |
| 手机剩余空间不足 | 空间不够 | 清理空间（视频上限 128 GiB、场景包 2 GiB） |

### 9.5 导出失败

| 提示 | 原因 | 处理 |
| --- | --- | --- |
| 没有相册写入权限 | 首次没授权 | 设置 → WallpaperMobile → 照片 → 允许添加照片 |
| 实况照片失败 | 该编码不支持元数据轨 | 会自动回退为视频导出；用视频 + 系统「照片随机播放」 |
| 无法截取这一帧 | 时间点超出时长 | 换一个时间点 |

### 9.6 Sideloadly 报错

| 报错 | 处理 |
| --- | --- |
| `Could not find Apple Devices`/`iTunes not found` | 装 Apple Devices（Microsoft Store）或官网 iTunes |
| `Failed to obtain anisette` | 换网络；或更新 Sideloadly 到最新版 |
| `The maximum number of apps for free development profiles has been reached` | 免费账号最多 3 个自签 App，删掉其他的 |
| `Device not found` | 数据线接触不良 / 换线；确认 iPad 已「信任此电脑」 |
| 安装成功但闪退 | 没信任证书 或 没开开发者模式（见 5.1） |

---

## 阶段 10 · 后续怎么改代码

工程是「脚本生成 xcodeproj」的结构，改完源码要重生成工程并推送：

```powershell
cd D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios

# 新增/删除 swift 文件后必须跑，否则新文件不会进 target
python Tools\generate_project.py
python Tools\validate_project.py     # 期望输出 "no problems found"

git add -A
git commit -m "描述你改了什么"
git push                            # 自动触发构建
```

改了图标 / 配色：

```powershell
python Tools\make_assets.py
```

改了 `Info.plist` 的 bundle id（想换成自己的）：

```powershell
# 编辑 Tools\generate_project.py 顶部：APP_BUNDLE_ID = "com.你的名字.WallpaperMobile"
python Tools\generate_project.py
```

---

## 一句话总结

**推 GitHub → 跑 Actions → 下 IPA → Sideloadly 签名 → 信任证书 → 开开发者模式**。
第一次失败是正常的（代码没在 Mac 上编译过），把 CI 打印的 `error:` 发我，一两轮就能过。
