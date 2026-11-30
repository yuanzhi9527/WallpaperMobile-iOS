"""Applies the compile fixes reported by CI run #3 (see ci-logs/errors.md).

Run from the repo root:  python Tools/fix_batch1.py
Idempotent: every replacement checks for the target string first.
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "WallpaperMobile"
changed = []


def patch(relpath, replacements):
    path = ROOT / relpath
    text = path.read_text(encoding="utf-8")
    original = text
    for old, new in replacements:
        if old not in text:
            print("  skip (not found): %s" % old.splitlines()[0][:70])
            continue
        text = text.replace(old, new)
    if text != original:
        path.write_text(text, encoding="utf-8")
        changed.append(relpath)
        print("  patched %s" % relpath)
    else:
        print("  unchanged %s" % relpath)


def main():
    print("== ProtoReader keeps its raw bytes ==")
    patch(
        "WallpaperMobile/Steam/Proto.swift",
        [
            (
                "struct ProtoReader {\n"
                "    private var fields: [Int: [ProtoValue]] = [:]\n\n"
                "    init(_ data: Data) {\n",
                "struct ProtoReader {\n"
                "    private var fields: [Int: [ProtoValue]] = [:]\n"
                "    /// Raw bytes this message was parsed from. Needed to parse a\n"
                "    /// nested message whose field number is only known at runtime.\n"
                "    private(set) var raw: Data = Data()\n\n"
                "    init(_ data: Data) {\n"
                "        raw = data\n",
            ),
        ],
    )

    print("== SteamMessages: nested message bytes + littleEndian ==")
    patch(
        "WallpaperMobile/Steam/SteamMessages.swift",
        [
            ("SteamPublishedFile.parse(raw.data)", "SteamPublishedFile.parse(raw.raw)"),
            ("SteamPublishedFile.parse(first.data)", "SteamPublishedFile.parse(first.raw)"),
            ("let c = ProtoReader(raw.data)", "let c = ProtoReader(raw.raw)"),
            (
                "        var raw = msg.rawValue | protoFlag\n"
                "        var length = UInt32(headerData.count)\n"
                "        withUnsafeBytes(of: &raw.littleEndian) { out.append(contentsOf: $0) }\n"
                "        withUnsafeBytes(of: &length.littleEndian) { out.append(contentsOf: $0) }",
                "        let raw = msg.rawValue | protoFlag\n"
                "        let length = UInt32(headerData.count)\n"
                "        withUnsafeBytes(of: raw.littleEndian) { out.append(contentsOf: $0) }\n"
                "        withUnsafeBytes(of: length.littleEndian) { out.append(contentsOf: $0) }",
            ),
        ],
    )

    print("== SteamSession: EResult takes Int32 ==")
    patch(
        "WallpaperMobile/Steam/SteamSession.swift",
        [
            (
                "waiter.resume(throwing: SteamError.logon(EResult(rawValue: packet.body.first ?? 0) ?? .fail))",
                "let code = Int32(bitPattern: UInt32(packet.body.first ?? 0))\n"
                "                waiter.resume(throwing: SteamError.logon(EResult(rawValue: code) ?? .fail))",
            ),
        ],
    )

    print("== WorkshopDownloader: optional project ==")
    patch(
        "WallpaperMobile/Steam/WorkshopDownloader.swift",
        [
            (
                'throw DownloadError.missingPayload(project.file.isEmpty ? "scene.pkg" : project.file)',
                'let declared = project?.file ?? ""\n'
                '            throw DownloadError.missingPayload(declared.isEmpty ? "scene.pkg" : declared)',
            ),
        ],
    )

    print("== DiscoverModel: drop self-assignment ==")
    patch(
        "WallpaperMobile/Store/DiscoverModel.swift",
        [
            (
                "        var normalized = newSettings.normalized()\n"
                "        normalized.text = normalized.text\n",
                "        let normalized = newSettings.normalized()\n",
            ),
        ],
    )

    print("== EffectOptions: Hashable for SavedItem ==")
    patch(
        "WallpaperMobile/Core/EffectOptions.swift",
        [
            ("struct LayerOptions: Codable, Equatable {",
             "struct LayerOptions: Codable, Equatable, Hashable {"),
            ("struct EffectOptions: Codable, Equatable {",
             "struct EffectOptions: Codable, Equatable, Hashable {"),
        ],
    )

    print()
    print("changed:", ", ".join(changed) if changed else "(nothing)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
