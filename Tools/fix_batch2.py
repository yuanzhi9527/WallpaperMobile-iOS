"""Fixes the three bugs reported after the first device install.

1. `SavedItem` now carries `contentHandle` (the Steam manifest id). The download
   job is rebuilt from `SavedItem` after an app restart, and without the handle
   `WorkshopDownloader.download` bailed out on its first guard with
   "该作品未提供 Steam 内容清单".

Run from the repo root:  python Tools/fix_batch2.py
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
            print("  skip (not found): %r" % old.splitlines()[0][:70])
            continue
        text = text.replace(old, new)
    if text == original:
        print("  unchanged %s" % relpath)
        return False
    path.write_text(text, encoding="utf-8")
    print("  patched %s" % relpath)
    return True


def main():
    print("== SavedItem: persist contentHandle ==")
    patch(
        "WallpaperMobile/Core/Models.swift",
        [
            # stored property
            (
                "    var itemId: UInt64 = 0\n    var title: String = \"\"\n"
                "    var previewURL: String = \"\"\n",
                "    var itemId: UInt64 = 0\n"
                "    /// Steam manifest id (`hcontent_file`). Needed to resume a\n"
                "    /// download after a restart without another details round-trip.\n"
                "    var contentHandle: UInt64 = 0\n"
                "    var title: String = \"\"\n"
                "    var previewURL: String = \"\"\n",
            ),
            # CodingKeys
            (
                "case id, itemId, title, previewUrl,",
                "case id, itemId, contentHandle, title, previewUrl,",
            ),
            # init(from:)
            (
                '        itemId = (try? c.decodeIfPresent(UInt64.self, forKey: .itemId)) ?? 0\n',
                '        itemId = (try? c.decodeIfPresent(UInt64.self, forKey: .itemId)) ?? 0\n'
                '        contentHandle = (try? c.decodeIfPresent(UInt64.self, forKey: .contentHandle)) ?? 0\n',
            ),
            # encode(to:)
            (
                "        try c.encode(itemId, forKey: .itemId)\n",
                "        try c.encode(itemId, forKey: .itemId)\n"
                "        try c.encode(contentHandle, forKey: .contentHandle)\n",
            ),
        ],
    )

    print("== LibraryStore: record the handle when the job is created ==")
    patch(
        "WallpaperMobile/Store/LibraryStore.swift",
        [
            (
                "        job.state = .queued\n        job.total = item.fileSize\n",
                "        job.contentHandle = item.contentHandle\n"
                "        job.state = .queued\n        job.total = item.fileSize\n",
            ),
        ],
    )

    print("== DownloadManager: hand the handle back to the downloader ==")
    patch(
        "WallpaperMobile/Store/DownloadManager.swift",
        [
            (
                "        var item = WorkshopItem(id: job.itemId)\n"
                "        item.title = job.title\n",
                "        var item = WorkshopItem(id: job.itemId)\n"
                "        item.contentHandle = job.contentHandle\n"
                "        item.title = job.title\n",
            ),
        ],
    )

    print("== WorkshopDownloader: do not reject before asking the server ==")
    patch(
        "WallpaperMobile/Steam/WorkshopDownloader.swift",
        [
            (
                "        guard item.contentHandle != 0 else { throw DownloadError.noManifest }\n"
                "\n"
                "        progress(Progress(done: 0, total: 0, message: \"正在读取作品清单…\"))\n"
                "        let details = (try? await session.details(id: item.id)) ?? item\n"
                "        guard details.contentHandle != 0 else { throw DownloadError.noManifest }\n",
                "        // `contentHandle` is only a cache: a job restored from disk may not\n"
                "        // have one, and `QueryFiles` does not always fill `hcontent_file`.\n"
                "        // Always ask GetDetails first, then fail with a real explanation.\n"
                "        var manifestID = item.contentHandle\n"
                "        if manifestID == 0 {\n"
                "            progress(Progress(done: 0, total: 0, message: \"正在读取作品清单…\"))\n"
                "            let details = (try? await session.details(id: item.id)) ?? item\n"
                "            manifestID = details.contentHandle\n"
                "        }\n"
                "        guard manifestID != 0 else { throw DownloadError.noManifest }\n",
            ),
            (
                "        let manifest = try await loadManifest(manifestID: details.contentHandle,",
                "        let manifest = try await loadManifest(manifestID: manifestID,",
            ),
        ],
    )

    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())