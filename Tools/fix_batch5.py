"""Fixes the guard-code login failing with "账号或密码不正确", and the log viewer
never opening.

1. `parsePoll` read the refresh token from field 3. In the current Steam layout
   field 2 is `refresh_token` and field 3 is `access_token`; sending the access
   token to `CMsgClientLogon.access_token` is rejected as InvalidPassword. Read
   field 2 first, fall back to 3, and log a field/length inventory so this can be
   confirmed from the device log.

2. The account name is taken from the address the user typed instead of from the
   poll response, which may not carry it at all.

3. A failed login left `phase == .connecting` and `isAuthenticating == true`, so
   browsing stayed blocked ("共 0 个作品" + spinner forever). Clean up on failure.

4. `GeneralSettingsSheet` chained two `.sheet(isPresented:)` modifiers on one
   view; SwiftUI only honours the first, so 诊断日志 never opened. Use one sheet
   driven by an enum.

Run from the repo root:  python Tools/fix_batch5.py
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
    print("== Proto: field inventory for diagnostics ==")
    patch(
        "WallpaperMobile/Steam/Proto.swift",
        [
            (
                "    private static func readVarint(_ data: Data, _ start: Data.Index)",
                "    /// Lists `field:type(length)` without decoding values. Used to find out\n"
                "    /// which field carries a token when a response layout is uncertain.\n"
                "    /// Contents are never printed: only lengths, so tokens stay out of logs.\n"
                "    static func fieldSummary(_ data: Data) -> String {\n"
                "        var parts: [String] = []\n"
                "        var index = data.startIndex\n"
                "        let end = data.endIndex\n"
                "        while index < end, parts.count < 40 {\n"
                "            guard let (key, afterKey) = readVarint(data, index) else { break }\n"
                "            let field = Int(key >> 3)\n"
                "            let wire = Int(key & 7)\n"
                "            index = afterKey\n"
                "            switch wire {\n"
                "            case 0:\n"
                "                guard let (value, next) = readVarint(data, index) else {\n"
                "                    return parts.joined(separator: \" \")\n"
                "                }\n"
                '                parts.append("\\(field):varint(\\(value))")\n'
                "                index = next\n"
                "            case 1:\n"
                '                parts.append("\\(field):fixed64")\n'
                "                index += 8\n"
                "            case 2:\n"
                "                guard let (len, next) = readVarint(data, index) else {\n"
                "                    return parts.joined(separator: \" \")\n"
                "                }\n"
                "                let count = Int(len)\n"
                "                index = next\n"
                '                parts.append("\\(field):bytes(\\(count))")\n'
                "                index += count\n"
                "            case 5:\n"
                '                parts.append("\\(field):fixed32")\n'
                "                index += 4\n"
                "            default:\n"
                "                return parts.joined(separator: \" \")\n"
                "            }\n"
                "            if index > end { break }\n"
                "        }\n"
                "        return parts.joined(separator: \" \")\n"
                "    }\n"
                "\n"
                "    private static func readVarint(_ data: Data, _ start: Data.Index)",
            ),
        ],
    )

    print("== PollAuthSessionStatus: read the documented fields ==")
    patch(
        "WallpaperMobile/Steam/SteamMessages.swift",
        [
            (
                "    struct PollResult {\n"
                "        var newClientID: UInt64\n"
                "        var refreshToken: String\n"
                "        var accessToken: String\n"
                "        var accountName: String\n"
                "    }\n"
                "\n"
                "    static func parsePoll(_ data: Data) -> PollResult {\n"
                "        let r = ProtoReader(data)\n"
                "        return PollResult(\n"
                "            newClientID: r.uint(1) ?? 0,\n"
                '            refreshToken: r.string(3) ?? "",\n'
                '            accessToken: r.string(4) ?? "",\n'
                '            accountName: r.string(6) ?? ""\n'
                "        )\n"
                "    }\n",
                "    struct PollResult {\n"
                "        var newClientID: UInt64\n"
                "        var refreshToken: String\n"
                "        var accessToken: String\n"
                "        var accountName: String\n"
                "        /// Field/length inventory; tokens are never included.\n"
                "        var fieldDump: String = \"\"\n"
                "    }\n"
                "\n"
                "    /// `CAuthentication_PollAuthSessionStatus_Response`:\n"
                "    /// 1 client_id, 2 refresh_token, 3 access_token, 5 account_name.\n"
                "    ///\n"
                "    /// The previous mapping used 3/4/6, i.e. it sent the *access* token to\n"
                "    /// `CMsgClientLogon.access_token`, which Steam rejects as\n"
                "    /// InvalidPassword even though the password was right.\n"
                "    static func parsePoll(_ data: Data) -> PollResult {\n"
                "        let r = ProtoReader(data)\n"
                "        let field2 = r.string(2) ?? \"\"\n"
                "        let field3 = r.string(3) ?? \"\"\n"
                "        let field5 = r.string(5) ?? \"\"\n"
                "        let field6 = r.string(6) ?? \"\"\n"
                "        let refresh = field2.isEmpty ? field3 : field2\n"
                "        let access = field3.isEmpty ? field2 : field3\n"
                "        let name = field5.isEmpty ? field6 : field5\n"
                "        return PollResult(\n"
                "            newClientID: r.uint(1) ?? 0,\n"
                "            refreshToken: refresh,\n"
                "            accessToken: access,\n"
                "            accountName: name,\n"
                "            fieldDump: ProtoReader.fieldSummary(data)\n"
                "        )\n"
                "    }\n",
            ),
        ],
    )

    print("== SteamSession: log the poll shape ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                "                  let result = SteamAuthMessages.parsePoll(body)\n",
                "                  let result = SteamAuthMessages.parsePoll(body)\n"
                '                  Log.debug("Steam", "poll 字段：\\(result.fieldDump)")\n',
            ),
        ],
    )

    print("== AccountStore: remember the entered name, recover from a failed login ==")
    patch(
        "WallpaperMobile/Store/AccountStore.swift",
        [
            (
                "    private var lastRestoreAttempt = Date.distantPast\n",
                "    private var lastRestoreAttempt = Date.distantPast\n"
                "    /// The name the user typed; Steam's poll response may omit it.\n"
                "    private var pendingAccountName = \"\"\n",
            ),
            (
                "        isBusy = true\n"
                "        defer { isBusy = false }\n"
                "        phase = .connecting\n"
                "        do {\n"
                "            let challenge = try await session.beginPasswordLogin(account: account,\n",
                "        isBusy = true\n"
                "        defer { isBusy = false }\n"
                "        phase = .connecting\n"
                "        pendingAccountName = account.trimmingCharacters(in: .whitespaces)\n"
                "        do {\n"
                "            let challenge = try await session.beginPasswordLogin(account: account,\n",
            ),
            (
                "        let result = try await session.pollAuthorization()\n"
                "        // Persist before the logon so a crash still leaves a usable token, and\n"
                "        // use the account name the user typed when Steam omits it.\n"
                "        let name = result.accountName.isEmpty ? Preferences.lastAccountName : result.accountName\n",
                "        let result = try await session.pollAuthorization()\n"
                "        Log.info(\"账号\", \"poll 结果：token \\(result.refreshToken.count)B 账号名=\\(result.accountName.isEmpty ? \"(空)\" : result.accountName)\")\n"
                "        // Persist before the logon so a crash still leaves a usable token.\n"
                "        // The typed name is authoritative: the poll response can omit it.\n"
                "        var name = result.accountName\n"
                "        if name.isEmpty { name = pendingAccountName }\n"
                "        if name.isEmpty { name = Preferences.lastAccountName }\n",
            ),
            (
                "        } catch {\n"
                "            phase = .offline\n"
                "            socketAlive = false\n"
                "            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                "            throw error\n"
                "        }\n"
                "\n"
                "        accountName = name\n",
                "        } catch {\n"
                "            phase = .offline\n"
                "            socketAlive = false\n"
                "            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                "            // Release the auth lock, otherwise browsing stays blocked forever.\n"
                "            await session.cancelAuthorization()\n"
                "            Task { await self.ensureBrowsing() }\n"
                "            throw error\n"
                "        }\n"
                "\n"
                "        accountName = name\n"
                "        pendingAccountName = \"\"\n",
            ),
            (
                "    func cancelLogin() async {\n"
                "        await session.cancelAuthorization()\n"
                "        phase = canBrowse ? .anonymous : .offline\n"
                "    }\n",
                "    func cancelLogin() async {\n"
                "        await session.cancelAuthorization()\n"
                "        pendingAccountName = \"\"\n"
                "        phase = canBrowse ? .anonymous : .offline\n"
                "        if phase == .offline { Task { await self.ensureBrowsing() } }\n"
                "    }\n",
            ),
        ],
    )

    print("== Settings: one sheet, two destinations ==")
    patch(
        "WallpaperMobile/Features/Settings/GeneralSettingsSheet.swift",
        [
            (
                "    @State private var showAssist = false\n"
                "    @State private var showLogs = false\n",
                "    /// SwiftUI silently ignores a second `.sheet` on the same view, so both\n"
                "    /// destinations share one presentation slot.\n"
                "    private enum Route: String, Identifiable {\n"
                "        case assist, logs\n"
                "        var id: String { rawValue }\n"
                "    }\n"
                "\n"
                "    @State private var route: Route?\n",
            ),
            (
                "        .sheet(isPresented: $showAssist) {\n"
                "            assistCard\n"
                "        }\n"
                "        .sheet(isPresented: $showLogs) {\n"
                "            LogView()\n"
                "        }\n",
                "        .sheet(item: $route) { destination in\n"
                "            switch destination {\n"
                "            case .assist: assistCard\n"
                "            case .logs: LogView()\n"
                "            }\n"
                "        }\n",
            ),
            (
                "        Button {\n"
                "            showAssist = true\n",
                "        Button {\n"
                "            route = .assist\n",
            ),
            (
                "        Button {\n"
                "            showLogs = true\n",
                "        Button {\n"
                "            route = .logs\n",
            ),
        ],
    )


if __name__ == "__main__":
    sys.exit(main())