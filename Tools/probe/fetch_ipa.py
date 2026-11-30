"""Downloads the newest CI build of the app and reports what it contains.

Usage:
    python Tools/probe/fetch_ipa.py              # download to build/
    python Tools/probe/fetch_ipa.py --to PATH    # download to a specific file

Works without a GitHub token: the workflow publishes the IPA to the
repository's `latest` Release, and public Release assets are anonymously
downloadable.

Reports: size, SHA-256, bundle id, version, minimum iOS, CPU slices, and
whether the bundle still carries a code signature (it must NOT, since
Sideloadly re-signs it).
"""

import hashlib
import os
import plistlib
import struct
import sys
import urllib.request
import zipfile

OWNER = "yuanzhi9527"
REPO = "WallpaperMobile-iOS"
TAG = "latest"
ASSET = "WallpaperMobile-unsigned.ipa"

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
URL = "https://github.com/%s/%s/releases/download/%s/%s" % (OWNER, REPO, TAG, ASSET)


def download(destination):
    os.makedirs(os.path.dirname(destination) or ".", exist_ok=True)
    request = urllib.request.Request(URL, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(request, timeout=300) as response, open(destination, "wb") as out:
        total = int(response.headers.get("Content-Length") or 0)
        read = 0
        while True:
            chunk = response.read(1 << 20)
            if not chunk:
                break
            out.write(chunk)
            read += len(chunk)
            if total:
                sys.stdout.write("\r%3d%%  %.1f/%.1f MB" % (100 * read // total, read / 2**20, total / 2**20))
                sys.stdout.flush()
    print()
    return destination


def report(path):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    print("file       :", path)
    print("size       :", "%.2f MB" % (size / 2**20))
    print("sha256     :", digest)

    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        # Entries are `Payload/WallpaperMobile.app/<file>`; the archive also
        # contains bare directory entries, so look for the `.app/` prefix
        # instead of taking the first entry.
        app_dirs = {n.split("/")[1] for n in names if n.startswith("Payload/") and "/" in n[8:]}
        if not app_dirs:
            print("!! no Payload/<App>.app/ in the archive")
            return 1
        root = sorted(app_dirs)[0]

        def read(rel):
            return archive.read("Payload/%s/%s" % (root, rel))

        info = plistlib.loads(read("Info.plist"))
        print("bundle id  :", info.get("CFBundleIdentifier"))
        print("version    :", info.get("CFBundleShortVersionString"), "(" + str(info.get("CFBundleVersion")) + ")")
        print("min iOS    :", info.get("MinimumOSVersion"))
        print("platform   :", ",".join(info.get("CFBundleSupportedPlatforms") or []))
        print("dark only  :", info.get("UIUserInterfaceStyle"))

        binary = read(root[: -len(".app")])
        magic = binary[:4]
        cputype, cpusub = struct.unpack("<ii", binary[4:12])
        # CPU_TYPE_ARM64 carries the ABI64 bit (0x01000000). Subtype 2 = arm64e;
        # everything else on arm64 is plain arm64 (A12 and later can run both).
        if cputype == 0x0100000C:
            arch = "arm64e" if (cpusub & 0xFF) == 2 else "arm64"
        else:
            arch = {7: "i386", 0x01000007: "x86_64"}.get(cputype, "unknown(%#x)" % cputype)
        print("executable :", "%.1f MB" % (len(binary) / 2**20), "magic", magic, "arch", arch)

        signed = any(name.startswith("Payload/%s/_CodeSignature" % root) for name in names)
        provisioned = any(name.endswith(".mobileprovision") for name in names)
        print("code signed:", signed, "(should be False - Sideloadly signs it)")
        print("provisioned:", provisioned, "(should be False)")

        resources = [n.rsplit("/", 1)[-1] for n in names if n.startswith("Payload/%s/" % root)]
        print("resources  :", ", ".join(sorted(resources)))
    return 0


def main():
    target = os.path.join(ROOT, "build", ASSET)
    for index, arg in enumerate(sys.argv):
        if arg == "--to" and index + 1 < len(sys.argv):
            target = sys.argv[index + 1]
    if "--report-only" not in sys.argv:
        print("downloading", URL)
        download(target)
    return report(target)


if __name__ == "__main__":
    sys.exit(main())
