"""Makes the login state honest everywhere.

`AccountStore.phase` used to say "已登录" while the underlying Steam socket was
gone, so downloads, comments and online playback all failed with
"尚未连接 Steam". These edits make every entry point ask the account store to
verify/reconnect the session first.

Run from the repo root:  python Tools/fix_batch3.py
Idempotent.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "WallpaperMobile"


def patch(relpath, replacements):
    path = ROOT / relpath
    text = path.read_text(encoding="utf-8")
    original = text
    for old, new in replacements:
        if old not in text:
            print("  skip (not found): %r" % old.splitlines()[0][:66])
            continue
        text = text.replace(old, new)
    if text == original:
        print("  unchanged %s" % relpath)
        return
    path.write_text(text, encoding="utf-8")
    print("  patched %s" % relpath)


def main():
    print("== AppModel: activate() + reconnect-aware start + download gate ==")
    patch(
        "WallpaperMobile/App/AppModel.swift",
        [
            (
                "        await account.restore()\n"
                "        // Even when the stored token cannot be used, browsing must still work.\n"
                "        if !account.canBrowse {\n"
                "            await account.browsePublicly()\n"
                "        }\n",
                "        await account.activate()\n"
                "        // Even when the stored token cannot be used, browsing must still work.\n"
                "        await account.ensureBrowsing()\n",
            ),
            (
                "    func requestDownload(_ item: WorkshopItem) {\n"
                "        guard account.isLoggedIn else {\n"
                '            toast.show("下载需要登录拥有 Wallpaper Engine 的 Steam 账号。")\n'
                "            showAccount = true\n"
                "            return\n"
                "        }\n",
                "    func requestDownload(_ item: WorkshopItem) {\n"
                "        guard !account.isLoggedIn else {\n"
                "            startDownload(item)\n"
                "            return\n"
                "        }\n"
                "        // A stored token may be enough; try it before asking for a password.\n"
                "        Task {\n"
                "            if await account.ensureLoggedIn() {\n"
                "                startDownload(item)\n"
                "            } else {\n"
                '                toast.show("下载需要登录拥有 Wallpaper Engine 的 Steam 账号。")\n'
                "                showAccount = true\n"
                "            }\n"
                "        }\n"
                "    }\n"
                "\n"
                "    private func startDownload(_ item: WorkshopItem) {\n",
            ),
        ],
    )

    print("== DownloadManager: verify the session before running a job ==")
    patch(
        "WallpaperMobile/Store/DownloadManager.swift",
        [
            (
                "        guard account.isLoggedIn else {\n"
                "            library.update(id: jobID) { job in\n"
                "                job.state = .error\n"
                '                job.error = "下载需要登录拥有 Wallpaper Engine 的 Steam 账号。"\n'
                '                job.message = ""\n'
                "            }\n"
                "            return\n"
                "        }\n",
                "        guard await account.ensureLoggedIn() else {\n"
                "            let message = account.lastError.isEmpty\n"
                '                ? "下载需要登录拥有 Wallpaper Engine 的 Steam 账号。"\n'
                "                : account.lastError\n"
                "            library.update(id: jobID) { job in\n"
                "                job.state = .error\n"
                "                job.error = message\n"
                '                job.message = ""\n'
                "            }\n"
                "            return\n"
                "        }\n",
            ),
        ],
    )

    print("== DetailSheet: online play refreshes the session first ==")
    patch(
        "WallpaperMobile/Features/Detail/DetailSheet.swift",
        [
            (
                "        guard app.account.isLoggedIn else {\n"
                '            app.toast.show("在线播放需要登录拥有 Wallpaper Engine 的 Steam 账号。")\n'
                "            app.showAccount = true\n"
                "            return\n"
                "        }\n"
                "        guard current.isSupported else {\n"
                '            app.toast.show("这个作品类型 iOS 暂不支持播放。")\n'
                "            return\n"
                "        }\n"
                "        // The player streams depot byte ranges on demand, nothing is saved.\n"
                "        // Keep the sheet open underneath so closing the player returns here.\n"
                "        app.onlineRequest = current\n"
                "    }\n",
                "        guard current.isSupported else {\n"
                '            app.toast.show("这个作品类型 iOS 暂不支持播放。")\n'
                "            return\n"
                "        }\n"
                "        let item = current\n"
                "        Task {\n"
                "            guard await app.account.ensureLoggedIn() else {\n"
                '                app.toast.show("在线播放需要登录拥有 Wallpaper Engine 的 Steam 账号。")\n'
                "                app.showAccount = true\n"
                "                return\n"
                "            }\n"
                "            // The player streams depot byte ranges on demand.\n"
                "            app.onlineRequest = item\n"
                "        }\n"
                "    }\n",
            ),
        ],
    )

    print("== DetailSheet: comments need a session too ==")
    patch(
        "WallpaperMobile/Features/Detail/DetailSheet.swift",
        [
            (
                "        await app.account.browsePublicly()\n",
                "        await app.account.ensureBrowsing()\n",
            ),
        ],
    )


if __name__ == "__main__":
    sys.exit(main())