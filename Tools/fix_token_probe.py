"""Finds the working token/logon combination empirically instead of guessing.

Device log after the previous fix:

    23:19:01  PollAuthSessionStatus ok 1544B
    23:19:03  候选 token #1 登录失败：invalidPassword
    23:19:05  候选 token #2 登录失败：invalidPassword

Both poll fields fail identically, so the poll field number is not the whole
story: either the token lives in a third field, or `CMsgClientLogon` is being
built in a shape Steam does not accept for token logon (it answers
invalidPassword when it sees an account name but no usable credential).

Instead of another guess this enumerates what is actually there:

  * every length-delimited field in the poll response that looks like an ASCII
    token becomes a candidate (with its field number and size),
  * each candidate is tried with and without `account_name`
    (`should_remember_password` follows the same switch),
  * the winning combination is written to the log and persisted.

Run from the repo root:  python Tools/fix_token_probe.py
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
    print("== ProtoReader: enumerate token-looking fields ==")
    patch(
        "WallpaperMobile/Steam/Proto.swift",
        [
            (
                "    /// Lists `field:type(length)` without decoding values.",
                "    /// One length-delimited field that decodes to printable ASCII.\n"
                "    struct TextField {\n"
                "        var field: Int\n"
                "        var value: String\n"
                "        var length: Int\n"
                "    }\n"
                "\n"
                "    /// Every length-delimited field whose payload is short, printable and\n"
                "    /// whitespace-free -- i.e. something that could be a token.\n"
                "    static func textFields(_ data: Data) -> [TextField] {\n"
                "        var result: [TextField] = []\n"
                "        var index = data.startIndex\n"
                "        let end = data.endIndex\n"
                "        while index < end {\n"
                "            guard let (key, afterKey) = readVarint(data, index) else { break }\n"
                "            index = afterKey\n"
                "            let field = Int(key >> 3)\n"
                "            let wire = Int(key & 7)\n"
                "            switch wire {\n"
                "            case 0:\n"
                "                guard let (_, next) = readVarint(data, index) else { return result }\n"
                "                index = next\n"
                "            case 1:\n"
                "                index += 8\n"
                "            case 2:\n"
                "                guard let (len, next) = readVarint(data, index) else { return result }\n"
                "                index = next\n"
                "                let count = Int(len)\n"
                "                if count >= 16, index + count <= end,\n"
                "                   let text = String(data: data[index..<(index + count)], encoding: .utf8),\n"
                "                   text.allSatisfy({ $0.isASCII && !$0.isWhitespace }) {\n"
                "                    result.append(TextField(field: field, value: text, length: count))\n"
                "                }\n"
                "                index += count\n"
                "            case 5:\n"
                "                index += 4\n"
                "            default:\n"
                "                return result\n"
                "            }\n"
                "            if index > end { break }\n"
                "        }\n"
                "        return result\n"
                "    }\n"
                "\n"
                "    /// Lists `field:type(length)` without decoding values.",
            ),
        ],
    )

    print("== PollResult: carry every candidate ==")
    patch(
        "WallpaperMobile/Steam/SteamMessages.swift",
        [
            (
                "    struct PollResult {\n"
                "        var newClientID: UInt64\n"
                "        var refreshToken: String\n"
                "        var accessToken: String\n"
                "        var accountName: String\n"
                "    }\n",
                "    struct PollResult {\n"
                "        var newClientID: UInt64\n"
                "        var refreshToken: String\n"
                "        var accessToken: String\n"
                "        var accountName: String\n"
                "        /// Every token-shaped field, most likely first.\n"
                "        var candidates: [ProtoReader.TextField] = []\n"
                "        /// Field/length inventory for the log (never the values).\n"
                "        var inventory: String = \"\"\n"
                "    }\n",
            ),
            (
                "    static func parsePoll(_ data: Data) -> PollResult {\n"
                "        let r = ProtoReader(data)\n"
                "        return PollResult(\n"
                "            newClientID: r.uint(1) ?? 0,\n"
                '            refreshToken: r.string(3) ?? "",\n'
                '            accessToken: r.string(2) ?? r.string(4) ?? "",\n'
                '            accountName: r.string(6) ?? ""\n'
                "        )\n"
                "    }\n",
                "    static func parsePoll(_ data: Data) -> PollResult {\n"
                "        let r = ProtoReader(data)\n"
                "        let fields = ProtoReader.textFields(data)\n"
                "        // Prefer the documented fields, then everything else by field order.\n"
                "        let preferred = [3, 2, 4, 5, 7, 8]\n"
                "        var ordered: [ProtoReader.TextField] = []\n"
                "        var seen = Set<String>()\n"
                "        for number in preferred {\n"
                "            for field in fields where field.field == number && !seen.contains(field.value) {\n"
                "                seen.insert(field.value)\n"
                "                ordered.append(field)\n"
                "            }\n"
                "        }\n"
                "        for field in fields where !seen.contains(field.value) {\n"
                "            seen.insert(field.value)\n"
                "            ordered.append(field)\n"
                "        }\n"
                "        return PollResult(\n"
                "            newClientID: r.uint(1) ?? 0,\n"
                '            refreshToken: r.string(3) ?? "",\n'
                '            accessToken: r.string(2) ?? r.string(4) ?? "",\n'
                '            accountName: r.string(6) ?? "",\n'
                "            candidates: ordered,\n"
                "            inventory: ProtoReader.fieldSummary(data)\n"
                "        )\n"
                "    }\n",
            ),
        ],
    )

    print("== Logon: shape switch (account name + remember-password) ==")
    patch(
        "WallpaperMobile/Steam/SteamMessages.swift",
        [
            (
                "    static func tokenLogon(accountName: String, accessToken: String, loginID: UInt32,\n"
                "                             machineID: Data, machineName: String, cellID: UInt32) -> (header: SteamHeader, body: Data) {",
                "    static func tokenLogon(accountName: String, accessToken: String, loginID: UInt32,\n"
                "                             machineID: Data, machineName: String, cellID: UInt32,\n"
                "                             includeAccountName: Bool = true) -> (header: SteamHeader, body: Data) {",
            ),
            (
                '          w.string(50, accountName)\n'
                '          w.string(96, machineName)\n'
                '          w.bool(102, true)\n'
                '          w.string(108, accessToken)\n',
                '          if includeAccountName {\n'
                '              w.string(50, accountName)\n'
                '              w.bool(8, true)\n'
                '          }\n'
                '          w.string(96, machineName)\n'
                '          w.bool(102, true)\n'
                '          w.string(108, accessToken)\n',
            ),
        ],
    )

    print("== SteamSession: pass the shape through ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                "    func logon(token: String, accountName: String) async throws {",
                "    func logon(token: String, accountName: String, includeAccountName: Bool = true) async throws {",
            ),
            (
                "            cellID: cellID\n"
                "        )\n"
                "        try await performLogon(header: header, body: body)\n"
                "        status = .loggedIn(name: accountName)",
                "            cellID: cellID,\n"
                "            includeAccountName: includeAccountName\n"
                "        )\n"
                "        try await performLogon(header: header, body: body)\n"
                "        status = .loggedIn(name: accountName)",
            ),
            (
                '                  let result = SteamAuthMessages.parsePoll(body)\n',
                '                  let result = SteamAuthMessages.parsePoll(body)\n'
                '                  Log.debug("Steam", "poll 字段 \\(result.inventory)")\n',
            ),
        ],
    )

    print("== AccountStore: try candidate x shape, log the winner ==")
    patch(
        "WallpaperMobile/Store/AccountStore.swift",
        [
            (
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
                '                Log.info("账号", "登录成功（候选 token #\\(index + 1)，\\(token.count)B）")\n'
                "                return\n"
                "            } catch {\n"
                "                lastFailure = error\n"
                "                lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                '                Log.warn("账号", "候选 token #\\(index + 1) 登录失败：\\(lastError)")\n'
                "            }\n"
                "        }\n"
                "        phase = .offline\n"
                "        throw lastFailure ?? SteamError.auth(.fail)\n",
                "        let result = try await session.pollAuthorization()\n"
                "        let name = result.accountName\n"
                "        var lastFailure: Error?\n"
                "        // At most two token candidates x two logon shapes: enough to identify\n"
                "        // the real combination without hammering Steam's login endpoint.\n"
                "        let tokens = result.candidates.prefix(2)\n"
                "        for candidate in tokens {\n"
                "            for includeAccountName in [true, false] {\n"
                "                do {\n"
                "                    try await session.logon(token: candidate.value,\n"
                "                                            accountName: name,\n"
                "                                            includeAccountName: includeAccountName)\n"
                "                    if persistent {\n"
                "                        KeychainStore.save(candidate.value, account: name)\n"
                "                    }\n"
                "                    Preferences.lastAccountName = name\n"
                "                    accountName = name\n"
                "                    phase = .loggedIn\n"
                "                    lastError = \"\"\n"
                "                    Log.info(\"账号\", \"登录成功 field=\\(candidate.field) \\(candidate.length)B 带账号名=\\(includeAccountName)\")\n"
                "                    return\n"
                "                } catch {\n"
                "                    lastFailure = error\n"
                "                    lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription\n"
                "                    Log.warn(\"账号\", \"失败 field=\\(candidate.field) \\(candidate.length)B 带账号名=\\(includeAccountName)：\\(lastError)\")\n"
                "                }\n"
                "            }\n"
                "        }\n"
                "        phase = .offline\n"
                "        throw lastFailure ?? SteamError.auth(.fail)\n",
            ),
        ],
    )


if __name__ == "__main__":
    sys.exit(main())