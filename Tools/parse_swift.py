"""Parses every Swift file with the real Swift frontend (syntax only).

Requires the Swift toolchain (swift-frontend). On Windows it also needs a
Windows 10 SDK for the Clang importer; on macOS Xcode provides it.

    python Tools/parse_swift.py            # parse all, print failures
    python Tools/parse_swift.py --apple    # compile for Apple target (macOS/CI)

`-parse` catches genuine syntax errors (unbalanced closures, bad string
literals, missing commas in argument lists) that brace counting cannot see.
It does not type-check, so missing members/imports still need a real build.
"""

import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

CANDIDATES = [
    os.path.expandvars(r"%LOCALAPPDATA%\Programs\Swift\Toolchains\6.4.3+Asserts\usr\bin\swift-frontend.exe"),
    os.path.expandvars(r"%LOCALAPPDATA%\Programs\Swift\Toolchains\6.4.3+Asserts\usr\bin\swiftc.exe"),
    "/usr/bin/swiftc",
    "/usr/bin/swift-frontend",
]


def find_frontend():
    override = os.environ.get("SWIFT_FRONTEND")
    if override and os.path.exists(override):
        return override
    for candidate in CANDIDATES:
        if os.path.exists(candidate):
            return candidate
    return None


def swift_files():
    for base in ("WallpaperMobile", "WallpaperMobileTests"):
        for dirpath, _dirnames, filenames in os.walk(os.path.join(ROOT, base)):
            for name in sorted(filenames):
                if name.endswith(".swift"):
                    yield os.path.join(dirpath, name)


def parse(frontend, path):
    command = [frontend, "-parse", path]
    if frontend.endswith("swiftc.exe") or frontend.endswith("swiftc"):
        command = [frontend, "-frontend", "-parse", path]
    try:
        completed = subprocess.run(command, capture_output=True, text=True, timeout=180)
    except (OSError, subprocess.SubprocessError) as error:
        return False, "cannot run %s: %s" % (frontend, error)
    if completed.returncode == 0:
        return True, ""
    message = (completed.stderr or completed.stdout or "").strip()
    return False, message


def main():
    frontend = find_frontend()
    if not frontend:
        print("swift-frontend not found; set SWIFT_FRONTEND or install Xcode/Swift")
        return 2
    print("using", frontend)

    failures = []
    files = list(swift_files())
    for path in files:
        ok, message = parse(frontend, path)
        if not ok:
            failures.append((os.path.relpath(path, ROOT), message))

    print("parsed %d file(s), %d failure(s)" % (len(files), len(failures)))
    for name, message in failures:
        print("\n=== %s ===" % name)
        # Keep the interesting part: error lines only.
        for line in message.splitlines():
            if "error:" in line or line.strip().startswith("|"):
                print(line.rstrip())
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
