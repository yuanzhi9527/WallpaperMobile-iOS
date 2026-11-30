"""Instruments the failure-prone paths with the new in-app log.

Everything here was previously silent (`try?`, ignored OSStatus) or only went to
NSLog, which is invisible on a device. Each of these lines is what a bug report
needs to be actionable.

Run from the repo root:  python Tools/add_logging.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def patch(relpath, replacements):
    path = ROOT / relpath
    text = path.read_text(encoding="utf-8")
    original = text
    for old, new in replacements:
        if old not in text:
            print("  skip (not found): %r" % old.splitlines()[0][:66])
            continue
        text = text.replace(old, new, 1)
    if text == original:
        print("  unchanged %s" % relpath)
        return
    path.write_text(text, encoding="utf-8")
    print("  patched %s" % relpath)


def main():
    print("== SteamSession: logon / service calls / connect ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                "    private func performLogon(header: SteamHeader, body: Data) async throws {\n"
                "        let reply = try await queueLogon(header: header, body: body)\n"
                "        let result = SteamLogon.parseLogonResponse(reply.body)\n"
                "        guard result.result == .ok else {\n"
                "            throw SteamError.logon(result.result)\n"
                "        }\n",
                "    private func performLogon(header: SteamHeader, body: Data) async throws {\n"
                '        Log.info("Steam", "发送 Logon 请求")\n'
                "        let reply = try await queueLogon(header: header, body: body)\n"
                "        let result = SteamLogon.parseLogonResponse(reply.body)\n"
                "        guard result.result == .ok else {\n"
                '            Log.error("Steam", "Logon 被拒绝：\\(result.result) \\(result.result.display)")\n'
                "            throw SteamError.logon(result.result)\n"
                "        }\n"
                '        Log.info("Steam", "Logon 成功 steamID=\\(reply.header.steamID) cell=\\(result.cellID)")\n',
            ),
            (
                "    func call(_ method: String, _ request: Data, timeout: TimeInterval = 35) async throws -> Data {\n"
                "        try await openSocket()\n",
                "    func call(_ method: String, _ request: Data, timeout: TimeInterval = 35) async throws -> Data {\n"
                "        let started = Date()\n"
                "        do {\n"
                "            let data = try await callUnlogged(method, request, timeout: timeout)\n"
                '            Log.debug("Steam", "\\(method) ok \\(Int(Date().timeIntervalSince(started) * 1000))ms \\(data.count)B")\n'
                "            return data\n"
                "        } catch {\n"
                '            Log.error("Steam", "\\(method) 失败：\\(error.localizedDescription)")\n'
                "            throw error\n"
                "        }\n"
                "    }\n"
                "\n"
                "    private func callUnlogged(_ method: String, _ request: Data, timeout: TimeInterval) async throws -> Data {\n"
                "        try await openSocket()\n",
            ),
            (
                "    private func openSocket() async throws {\n"
                "        if socket != nil { return }\n"
                "        status = .connecting\n"
                "        var lastError: Error = SteamError.connection(\"\")\n"
                "        for host in hosts() {\n"
                "            do {\n"
                "                try await openSocket(host: host)\n",
                "    private func openSocket() async throws {\n"
                "        if socket != nil { return }\n"
                "        status = .connecting\n"
                '        Log.info("Steam", "开始建立 WebSocket 连接")\n'
                "        var lastError: Error = SteamError.connection(\"\")\n"
                "        for host in hosts() {\n"
                "            do {\n"
                "                try await openSocket(host: host)\n"
                '                Log.info("Steam", "已连接 \\(host)")\n',
            ),
            (
                "            } catch {\n"
                "                lastError = error\n"
                "                socket?.cancel(with: .goingAway, reason: nil)\n",
                "            } catch {\n"
                "                lastError = error\n"
                '                Log.warn("Steam", "连接失败 \\(host)：\\(error.localizedDescription)")\n'
                "                socket?.cancel(with: .goingAway, reason: nil)\n",
            ),
        ],
    )

    print("== SteamSession: log disconnects through the log ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                '            NSLog("[WallpaperMobile] transport lost: %@", error.localizedDescription)\n',
                '            Log.warn("Steam", "连接中断：\\(error.localizedDescription)")\n',
            ),
        ],
    )

    print("== KeychainStore: log the OSStatus instead of ignoring it ==")
    patch(
        "WallpaperMobile/Core/Persistence.swift",
        [
            (
                '            NSLog("[WallpaperMobile] token stored in keychain for %@", account)\n',
                '            Log.info("凭据", "refresh token 已写入钥匙串（\\(account)）")\n',
            ),
            (
                '        NSLog("[WallpaperMobile] keychain save failed (%d), using file fallback", status)\n',
                '        Log.warn("凭据", "钥匙串写入失败 \\(status)，改用受保护文件")\n',
            ),
            (
                '            NSLog("[WallpaperMobile] token restored from file fallback (%@)", account)\n',
                '            Log.info("凭据", "从文件回退中恢复 token（\\(account)）")\n',
            ),
            (
                '            NSLog("[WallpaperMobile] token file fallback failed: %@", error.localizedDescription)\n',
                '            Log.error("凭据", "文件回退写入失败：\\(error.localizedDescription)")\n',
            ),
        ],
    )

    print("== AccountStore: log every phase decision ==")
    patch(
        "WallpaperMobile/Store/AccountStore.swift",
        [
            (
                "    private func transportLost() {\n"
                "        socketAlive = false\n",
                "    private func transportLost() {\n"
                '        Log.warn("账号", "传输层断开，phase=\\(phase)")\n'
                "        socketAlive = false\n",
            ),
            (
                "        } catch {\n"
                "            phase = .offline\n"
                "            socketAlive = false\n"
                "            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                '            NSLog("[WallpaperMobile] token logon failed: %@", lastError)\n'
                "            return false\n"
                "        }\n",
                "        } catch {\n"
                "            phase = .offline\n"
                "            socketAlive = false\n"
                "            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                '            Log.error("账号", "token 登录失败：\\(lastError)")\n'
                "            return false\n"
                "        }\n",
            ),
            (
                "            await session.disconnect()\n"
                "            try await session.logonAnonymous()\n",
                '            Log.info("账号", "使用匿名会话浏览")\n'
                "            await session.disconnect()\n"
                "            try await session.logonAnonymous()\n",
            ),
            (
                "        accountName = name\n"
                "        socketAlive = await session.isConnected\n",
                '        Log.info("账号", "登录完成：\\(name) 连接=\\(await session.isConnected)")\n'
                "        accountName = name\n"
                "        socketAlive = await session.isConnected\n",
            ),
        ],
    )

    print("== Downloader: log manifest + chunk failures ==")
    patch(
        "WallpaperMobile/Steam/WorkshopDownloader.swift",
        [
            (
                "        guard manifestID != 0 else { throw DownloadError.noManifest }\n"
                "\n"
                "        progress(Progress(done: 0, total: 0, message: \"正在读取作品清单…\"))\n",
                "        guard manifestID != 0 else { throw DownloadError.noManifest }\n"
                "\n"
                '        progress(Progress(done: 0, total: 0, message: "正在读取作品清单…"))\n',
            ),
        ],
    )

    print("== StreamLoader: log range requests ==")
    patch(
        "WallpaperMobile/Features/Player/WorkshopStreamLoader.swift",
        [
            (
                "            do {\n"
                "                if start < handle.size {\n"
                "                    let bytes = try await downloader.streamData(handle, offset: start, length: wanted)\n",
                "            do {\n"
                "                if start < handle.size {\n"
                "                    let bytes = try await downloader.streamData(handle, offset: start, length: wanted)\n"
                '                    Log.debug("播放", "范围 \\(start)+\\(wanted) -> \\(bytes.count)B")\n',
            ),
            (
                '            Self.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n'
                '            NSLog("[WallpaperMobile] stream prepare failed: %@", Self.lastError)\n',
                '            Self.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n'
                '            Log.error("播放", "在线播放准备失败：\\(Self.lastError)")\n',
            ),
        ],
    )

    print("== DiscoverModel: log query outcome ==")
    patch(
        "WallpaperMobile/Store/DiscoverModel.swift",
        [
            (
                "        } catch {\n"
                "            if Task.isCancelled { return }\n"
                "            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                "        }\n",
                "        } catch {\n"
                "            if Task.isCancelled { return }\n"
                "            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                '            Log.error("发现", "查询第 \\(target) 页失败：\\(errorMessage ?? "")")\n'
                "        }\n",
            ),
        ],
    )

    print("== DownloadManager: log job outcome ==")
    patch(
        "WallpaperMobile/Store/DownloadManager.swift",
        [
            (
                "            try promote(jobID: jobID, result: result)\n",
                '            Log.info("下载", "完成 \\(jobID) \\(result.size)B \\(result.payloadName)")\n'
                "            try promote(jobID: jobID, result: result)\n",
            ),
            (
                "                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                "                library.update(id: jobID) { job in\n"
                "                    job.state = .error\n",
                "                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                '                Log.error("下载", "任务 \\(jobID) 失败：\\(message)")\n'
                "                library.update(id: jobID) { job in\n"
                "                    job.state = .error\n",
            ),
        ],
    )


if __name__ == "__main__":
    sys.exit(main())