"""Fixes the last login failure, using evidence from the device log.

Device log (build 0.5.22, iPadOS 26.3):

    21:15:09  Logon 成功 steamID=...          <- anonymous logon for browsing
    21:15:36  PollAuthSessionStatus ok 1544B  <- fresh refresh token obtained
    21:15:36  refresh token 已写入钥匙串
    21:15:36  Logon 被拒绝：invalidParam Steam 返回错误（8）
    21:15:54  已连接 cmp1-hkg1 -> 97ms 后 "连接中断：Socket未连接"

Three distinct causes:

1. `logon(token:)` reused the connection that was already logged on anonymously.
   Steam rejects a second `CMsgClientLogon` on one connection with InvalidParam,
   which has nothing to do with the credentials. Every logon now starts from a
   clean socket: one connection, one logon.

2. Reverting the login module also removed the transport generation guard, so a
   receiver belonging to a replaced socket nulled the *new* socket right after
   "已连接" -- the 97 ms disconnects and all the "还未连接" cascades.

3. The refresh-token field number is still unconfirmed. Instead of guessing, try
   both candidates the poll response offers and persist whichever logs on,
   recording the winner in the log.

Run from the repo root:  python Tools/fix_login_final.py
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
            print("  SKIP (not found): %r" % old.splitlines()[0][:70])
            continue
        text = text.replace(old, new, 1)
    if text == original:
        print("  unchanged %s" % relpath)
        return
    path.write_text(text, encoding="utf-8")
    print("  patched %s" % relpath)


def main():
    print("== SteamSession: one logon per connection ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                "    func logonAnonymous() async throws {\n"
                "        try await openSocket()\n",
                "    func logonAnonymous() async throws {\n"
                "        // One logon per connection: reusing a socket that is already\n"
                "        // logged on makes Steam answer InvalidParam.\n"
                "        await reset()\n"
                "        try await openSocket()\n",
            ),
            (
                "    func logon(token: String, accountName: String) async throws {\n"
                "        try await openSocket()\n",
                "    func logon(token: String, accountName: String) async throws {\n"
                "        // The auth flow above used its own (anonymous) connection. Logging\n"
                "        // on again over it is what produced InvalidParam (EResult 8).\n"
                "        await reset()\n"
                "        try await openSocket()\n",
            ),
        ],
    )

    print("== SteamSession: transport generation guard (from the 97ms disconnects) ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                '    /// Kept for the diagnostics panel: whether a socket currently exists.\n'
                "    var isConnected: Bool { socket != nil }\n",
                '    /// Kept for the diagnostics panel: whether a socket currently exists.\n'
                "    var isConnected: Bool { socket != nil }\n"
                "\n"
                "    /// Bumped for every new socket. A receiver only reports a failure if it\n"
                "    /// still belongs to the current connection; otherwise a late error from a\n"
                "    /// replaced socket nulls the new one (\"已连接\" then dead 97 ms later).\n"
                "    private var connectionGeneration = 0\n",
            ),
            (
                "    func reset() async {\n"
                "        closed = true\n"
                "        receiver?.cancel()\n",
                "    func reset() async {\n"
                "        closed = true\n"
                "        connectionGeneration &+= 1\n"
                "        receiver?.cancel()\n",
            ),
            (
                "        socket = task\n"
                "        closed = false\n"
                "        lastPacketAt = Date()\n"
                "        startReceiver()\n",
                "        socket = task\n"
                "        closed = false\n"
                "        connectionGeneration &+= 1\n"
                "        let generation = connectionGeneration\n"
                "        lastPacketAt = Date()\n"
                "        startReceiver(generation: generation)\n",
            ),
            (
                "    private func startReceiver() {\n",
                "    private func startReceiver(generation: Int) {\n",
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
                "        socket = nil\n",
                "    private func handleDisconnect(_ error: Error, generation: Int) async {\n"
                "        guard generation == connectionGeneration else { return }\n"
                "        socket = nil\n",
            ),
            (
                "                if idle > 45 {\n"
                "                    await self.handleDisconnect(SteamError.timeout)\n",
                "                if idle > 45 {\n"
                "                    await self.handleDisconnect(SteamError.timeout, generation: generation)\n",
            ),
            (
                "    private func startHeartbeat() {\n",
                "    private func startHeartbeat(generation: Int) {\n",
            ),
            (
                "        try await send(EMSG: .clientHello, header: SteamHeader(steamID: 0), body: SteamLogon.hello())\n"
                "        startHeartbeat()\n",
                "        try await send(EMSG: .clientHello, header: SteamHeader(steamID: 0), body: SteamLogon.hello())\n"
                "        startHeartbeat(generation: generation)\n",
            ),
        ],
    )

    print("== Poll: expose both token candidates ==")
    patch(
        "WallpaperMobile/Steam/SteamMessages.swift",
        [
            (
                "    static func parsePoll(_ data: Data) -> PollResult {\n"
                "        let r = ProtoReader(data)\n"
                "        return PollResult(\n"
                "            newClientID: r.uint(1) ?? 0,\n"
                '            refreshToken: r.string(3) ?? "",\n'
                '            accessToken: r.string(4) ?? "",\n'
                '            accountName: r.string(6) ?? ""\n'
                "        )\n"
                "    }\n",
                "    /// Field numbers for the token have moved between Steam client versions,\n"
                "    /// and a wrong field yields a token that fails to log on. Read the two\n"
                "    /// plausible fields and let the caller try them in order.\n"
                "    static func parsePoll(_ data: Data) -> PollResult {\n"
                "        let r = ProtoReader(data)\n"
                "        return PollResult(\n"
                "            newClientID: r.uint(1) ?? 0,\n"
                '            refreshToken: r.string(3) ?? "",\n'
                '            accessToken: r.string(2) ?? r.string(4) ?? "",\n'
                '            accountName: r.string(6) ?? ""\n'
                "        )\n"
                "    }\n",
            ),
        ],
    )

    print("== AccountStore: try both tokens, keep the one that works ==")
    patch(
        "WallpaperMobile/Store/AccountStore.swift",
        [
            (
                "    /// Waits for the auth session to produce a refresh token, then logs on.\n"
                "    func completeLogin(persistent: Bool) async throws {\n"
                "        let result = try await session.pollAuthorization()\n"
                "        if persistent {\n"
                "            KeychainStore.save(result.refreshToken, account: result.accountName)\n"
                "        }\n"
                "        Preferences.lastAccountName = result.accountName\n"
                "        accountName = result.accountName\n"
                "        phase = .loggedIn\n"
                "        lastError = \"\"\n"
                "        // The auth session already authenticated us; make sure the CM is in a\n"
                "        // logged-on state for content calls.\n"
                "        try? await session.logon(token: result.refreshToken, accountName: result.accountName)\n"
                "    }\n",
                "    /// Waits for the auth session to produce a refresh token, then performs a\n"
                "    /// real CM logon.\n"
                "    ///\n"
                "    /// Two candidate tokens are tried in order because the poll response's\n"
                "    /// field layout has been observed to differ; whichever logs on is the one\n"
                "    /// we persist. The winner is logged so the mapping stops being a guess.\n"
                "    func completeLogin(persistent: Bool) async throws {\n"
                "        let result = try await session.pollAuthorization()\n"
                "        let name = result.accountName\n"
                "        var candidates = [result.refreshToken]\n"
                "        if !result.accessToken.isEmpty, result.accessToken != result.refreshToken {\n"
                "            candidates.append(result.accessToken)\n"
                "        }\n"
                "        var lastFailure: Error?\n"
                "        for (index, token) in candidates.enumerated() where !token.isEmpty {\n"
                "            do {\n"
                "                try await session.logon(token: token, accountName: name)\n"
                "                if persistent {\n"
                "                    KeychainStore.save(token, account: name)\n"
                "                }\n"
                "                Preferences.lastAccountName = name\n"
                "                accountName = name\n"
                "                phase = .loggedIn\n"
                "                lastError = \"\"\n"
                "                Log.info(\"账号\", \"登录成功（候选 token #\\(index + 1)，\\(token.count)B）\")\n"
                "                return\n"
                "            } catch {\n"
                "                lastFailure = error\n"
                "                lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                "                Log.warn(\"账号\", \"候选 token #\\(index + 1) 登录失败：\\(lastError)\")\n"
                "            }\n"
                "        }\n"
                "        phase = .offline\n"
                "        throw lastFailure ?? SteamError.auth(.fail)\n"
                "    }\n",
            ),
        ],
    )


if __name__ == "__main__":
    sys.exit(main())