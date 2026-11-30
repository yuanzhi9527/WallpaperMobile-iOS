"""Stops the Steam socket from being torn down mid-login.

Observed on device: entering the e-mail guard code reported "尚未连接 Steam。"
Two independent causes, both real:

1. `openSocket(host:)` starts a receiver task. When the socket is replaced, the
   *old* receiver can still deliver its failure and call `handleDisconnect`,
   which nulls the new socket. A connection generation counter fixes that.

2. `AccountStore` disconnected before browsing / token logon. A background
   discover refresh during login therefore killed the auth connection. The
   session now refuses to disconnect while an auth flow is pending, and callers
   skip reconnect work while authenticating.

3. `call()` retries once after a hard reconnect, because iOS closes the WebSocket
   when the app is suspended (switching to the Mail app for the code).

Run from the repo root:  python Tools/fix_batch4.py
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
    print("== SteamSession: connect generation + auth guard + retry ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            # 1. generation counter next to the status fields
            (
                "    /// Invoked when the transport drops, so the UI can stop claiming \"已登录\".\n",
                "    /// Bumped every time a socket is opened. A receiver only reacts to a\n"
                "    /// failure if it still belongs to the current connection, otherwise a\n"
                "    /// late error from a replaced socket would null the new one.\n"
                "    private var connectionGeneration = 0\n"
                "\n"
                "    /// True while a password/guard-code flow is waiting for Steam.\n"
                "    var isAuthenticating: Bool { pendingAuth != nil }\n"
                "\n"
                "    /// Invoked when the transport drops, so the UI can stop claiming \"已登录\".\n",
            ),
            # 2. do not tear the socket down while a login is in flight
            (
                "    func disconnect() async {\n        await reset()\n    }\n",
                "    func disconnect() async {\n"
                "        // A password login owns the connection; a background refresh must\n"
                "        // not kill it (that produced \"尚未连接 Steam\" on the guard-code sheet).\n"
                "        guard pendingAuth == nil else {\n"
                '            Log.warn("Steam", "登录进行中，忽略断线请求")\n'
                "            return\n"
                "        }\n"
                "        await reset()\n"
                "    }\n"
                "\n"
                "    /// Tears the socket down without touching `pendingAuth`, then lets the\n"
                "    /// next `call` reconnect. Used to retry a request after suspension.\n"
                "    private func hardReconnect() async {\n"
                "        connectionGeneration &+= 1\n"
                "        receiver?.cancel()\n"
                "        receiver = nil\n"
                "        heartbeat?.cancel()\n"
                "        heartbeat = nil\n"
                "        socket?.cancel(with: .goingAway, reason: nil)\n"
                "        socket = nil\n"
                "        for (_, continuation) in pending {\n"
                '            continuation.resume(throwing: SteamError.transport("正在重连，请重试。"))\n'
                "        }\n"
                "        pending.removeAll()\n"
                "        if let waiter = logonWaiter {\n"
                '            waiter.resume(throwing: SteamError.transport("正在重连，请重试。"))\n'
                "            logonWaiter = nil\n"
                "        }\n"
                "        status = .offline\n"
                "    }\n",
            ),
            # 3. tag the receiver with the generation it belongs to
            (
                "        let task = urlSession.webSocketTask(with: url)\n"
                "        task.resume()\n"
                "        socket = task\n"
                "        closed = false\n"
                "        lastPacketAt = Date()\n"
                "        startReceiver()\n",
                "        let task = urlSession.webSocketTask(with: url)\n"
                "        task.resume()\n"
                "        socket = task\n"
                "        closed = false\n"
                "        connectionGeneration &+= 1\n"
                "        let generation = connectionGeneration\n"
                "        lastPacketAt = Date()\n"
                "        startReceiver(generation: generation)\n",
            ),
            (
                "    private func startReceiver() {\n"
                "        receiver?.cancel()\n"
                "        receiver = Task { [weak self] in\n",
                "    private func startReceiver(generation: Int) {\n"
                "        receiver?.cancel()\n"
                "        receiver = Task { [weak self] in\n",
            ),
            (
                "                } catch {\n"
                "                    await self.handleDisconnect(error)\n"
                "                    return\n"
                "                }\n",
                "                } catch {\n"
                "                    await self.handleDisconnect(error, generation: generation)\n"
                "                    return\n"
                "                }\n",
            ),
            (
                "    private func handleDisconnect(_ error: Error) async {\n"
                "        let hadSocket = socket != nil\n",
                "    private func handleDisconnect(_ error: Error, generation: Int) async {\n"
                "        // A stale receiver must not clear the socket that replaced it.\n"
                "        guard generation == connectionGeneration else { return }\n"
                "        let hadSocket = socket != nil\n",
            ),
            # 4. one transparent retry after a reconnect
            (
                "        } catch {\n"
                '            Log.error("Steam", "\\(method) 失败：\\(error.localizedDescription)")\n'
                "            throw error\n"
                "        }\n"
                "    }\n",
                "        } catch {\n"
                '            Log.error("Steam", "\\(method) 失败：\\(error.localizedDescription)")\n'
                "            // iOS closes the WebSocket while the app is suspended, e.g. when\n"
                "            // the user switches to Mail to read a guard code. Reconnect and\n"
                "            // retry once: every unified call we make is a read.\n"
                "            if let steamError = error as? SteamError, steamError.isRecoverable {\n"
                '                Log.warn("Steam", "\\(method) 连接异常，重连后重试一次")\n'
                "                await hardReconnect()\n"
                "                let data = try await callUnlogged(method, request, timeout: timeout)\n"
                '                Log.info("Steam", "\\(method) 重试成功")\n'
                "                return data\n"
                "            }\n"
                "            throw error\n"
                "        }\n"
                "    }\n",
            ),
        ],
    )

    print("== SteamError: which failures are worth a retry ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                "    var errorDescription: String? {\n",
                "    /// Transport-level failures where a reconnect + retry is safe.\n"
                "    var isRecoverable: Bool {\n"
                "        switch self {\n"
                "        case .notConnected, .transport: return true\n"
                "        default: return false\n"
                "        }\n"
                "    }\n"
                "\n"
                "    var errorDescription: String? {\n",
            ),
        ],
    )

    print("== AccountStore: never reconnect over an in-flight login ==")
    patch(
        "WallpaperMobile/Store/AccountStore.swift",
        [
            (
                "    func browsePublicly(force: Bool = false) async {\n"
                "        if !force, canBrowse { return }\n",
                "    func browsePublicly(force: Bool = false) async {\n"
                "        guard !(await session.isAuthenticating) else { return }\n"
                "        if !force, canBrowse { return }\n",
            ),
            (
                "    private func attemptTokenLogon(token: String, account: String) async -> Bool {\n"
                "        phase = .connecting\n",
                "    private func attemptTokenLogon(token: String, account: String) async -> Bool {\n"
                "        guard !(await session.isAuthenticating) else { return false }\n"
                "        phase = .connecting\n",
            ),
            (
                "    func ensureBrowsing() async {\n"
                "        await refreshSocketState()\n",
                "    func ensureBrowsing() async {\n"
                "        // A password login owns the connection; do not disturb it.\n"
                "        guard !(await session.isAuthenticating) else { return }\n"
                "        await refreshSocketState()\n",
            ),
        ],
    )


if __name__ == "__main__":
    sys.exit(main())