"""Static sanity checks that do not need Xcode.

    python Tools/validate_project.py

Checks
  1. every app/test source file is referenced by the generated pbxproj,
  2. every object id referenced in the pbxproj is defined,
  3. balanced braces/parens per Swift file (string/comment aware enough),
  4. no U+FFFD replacement characters (a symptom of encoding damage),
  5. the view types RootView expects are actually declared,
  6. no obvious Swift 6-only or missing-import patterns.
"""

import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
APP = os.path.join(ROOT, "WallpaperMobile")
TESTS = os.path.join(ROOT, "WallpaperMobileTests")
PBXPROJ = os.path.join(ROOT, "WallpaperMobile.xcodeproj", "project.pbxproj")

problems = []
notes = []


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def swift_files():
    for base in (APP, TESTS):
        for dirpath, _dirnames, filenames in os.walk(base):
            for name in sorted(filenames):
                if name.endswith(".swift"):
                    yield os.path.join(dirpath, name)


def check_pbxproj():
    if not os.path.exists(PBXPROJ):
        problems.append("project.pbxproj missing - run Tools/generate_project.py")
        return
    text = read(PBXPROJ)
    defined = set(re.findall(r"^\t\t([0-9A-F]{24})\s*(?:/\*.*?\*/)?\s*=", text, re.M))
    referenced = set(re.findall(r"\b([0-9A-F]{24})\b", text))
    missing = referenced - defined
    if missing:
        problems.append("pbxproj refers to undefined ids: %s" % ", ".join(sorted(missing)[:8]))

    for dirpath, _dirnames, filenames in os.walk(APP):
        for name in filenames:
            if not name.endswith((".swift", ".c", ".h", ".plist")):
                continue
            if name.endswith("Info.plist"):
                continue
            if name not in text:
                problems.append("not in pbxproj: %s" % os.path.join(dirpath, name))
    notes.append("pbxproj: %d objects, %d references" % (len(defined), len(referenced)))


def strip_code(text):
    """Removes string literals and comments so brace counting is meaningful."""
    out = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            depth = 1
            while i < n and depth > 0:
                if text.startswith("/*", i):
                    depth += 1
                    i += 2
                elif text.startswith("*/", i):
                    depth -= 1
                    i += 2
                else:
                    i += 1
        elif ch == '"':
            # Raw strings are not used in this project.
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == '"':
                    i += 1
                    break
                i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def check_balance():
    for path in swift_files():
        raw = read(path)
        code = strip_code(raw)
        for opening, closing in (("{", "}"), ("(", ")"), ("[", "]")):
            if code.count(opening) != code.count(closing):
                problems.append("%s: unbalanced %s%s (%d vs %d)"
                                % (os.path.relpath(path, ROOT), opening, closing,
                                   code.count(opening), code.count(closing)))


def check_encoding():
    for base in (APP, TESTS, os.path.join(ROOT, "Docs")):
        for dirpath, _dirnames, filenames in os.walk(base):
            for name in filenames:
                if not name.endswith((".swift", ".md", ".plist", ".c", ".h")):
                    continue
                path = os.path.join(dirpath, name)
                text = read(path)
                if "\ufffd" in text:
                    problems.append("replacement character in %s" % os.path.relpath(path, ROOT))


REQUIRED_TYPES = [
    "DetailSheet", "FilterSheet", "AccountSheet", "GeneralSettingsSheet", "AboutSheet",
    "PlayerView", "DiscoverView", "FavoritesView", "SavedView",
]


def check_views():
    declared = set()
    owners = {}
    duplicates = []
    for path in swift_files():
        text = read(path)
        names = re.findall(
            r"^(?:@\w+\s+)?(?:public\s+|private\s+|internal\s+|final\s+)*"
            r"(?:struct|class|enum|actor|protocol)\s+(\w+)",
            text, re.M)
        for name in names:
            declared.add(name)
            if name in owners:
                duplicates.append("%s declared in %s and %s"
                                  % (name, os.path.relpath(owners[name], ROOT), os.path.relpath(path, ROOT)))
            else:
                owners[name] = path
    for name in REQUIRED_TYPES:
        if name not in declared:
            problems.append("missing view type: %s (RootView references it)" % name)
    for duplicate in duplicates:
        problems.append("duplicate symbol: " + duplicate)
    notes.append("declared types: %d" % len(declared))


def check_imports():
    needs = {
        "AVFoundation": ["AVPlayer(", "AVAsset", "AVAssetImageGenerator"],
        "Photos": ["PHPhotoLibrary", "PHAssetCreationRequest"],
        "Observation": ["@Observable"],
        "CommonCrypto": ["CCCrypt(", "CC_SHA1("],
        "Security": ["SecKeyCreateEncryptedData", "SecItemCopyMatching"],
        "JavaScriptCore": ["JSContext"],
    }
    for path in swift_files():
        text = read(path)
        for module, needles in needs.items():
            if any(needle in text for needle in needles):
                if "import %s" % module not in text:
                    problems.append("%s: uses %s but does not import it"
                                    % (os.path.relpath(path, ROOT), module))


def main():
    check_pbxproj()
    check_balance()
    check_encoding()
    check_views()
    check_imports()

    sources = list(swift_files())
    notes.append("swift files: %d, lines: %d"
                 % (len(sources), sum(read(p).count("\n") + 1 for p in sources)))
    for note in notes:
        print("·", note)
    if problems:
        print("\n%d problem(s):" % len(problems))
        for problem in problems:
            print("  -", problem)
        return 1
    print("\nno problems found")
    return 0


if __name__ == "__main__":
    sys.exit(main())