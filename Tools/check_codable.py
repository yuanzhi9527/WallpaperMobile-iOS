"""Finds Codable types whose CodingKeys do not cover every stored property.

Swift can synthesize `encode(to:)`/`init(from:)` independently. If a type
hand-writes one half and its `CodingKeys` lacks a case whose *identifier*
matches a stored property, the other half fails to synthesize with
"does not conform to protocol 'Encodable'".

That is exactly what broke `SavedItem` (`previewURL` vs `previewUrl`).

    python Tools/check_codable.py
"""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "WallpaperMobile"


def type_bodies(text, keyword):
    """Yields (name, body) for every `keyword Name ... { ... }`."""
    pattern = re.compile(r"\b%s\s+(\w+)\s*[:{]" % keyword)
    for match in pattern.finditer(text):
        name = match.group(1)
        brace = text.find("{", match.end() - 1)
        if brace < 0:
            continue
        depth = 0
        for index in range(brace, len(text)):
            if text[index] == "{":
                depth += 1
            elif text[index] == "}":
                depth -= 1
                if depth == 0:
                    yield name, text[brace + 1:index]
                    break


def stored_properties(body):
    """Instance `var x: T` / `let x: T` at one indent level, no computed ones."""
    props = []
    for line in body.splitlines():
        match = re.match(r"^    (?:var|let)\s+(\w+)\s*:", line)
        if not match:
            continue
        name = match.group(1)
        # Computed properties contain `{` on the same line.
        if "{" in line:
            continue
        props.append(name)
    return props


def coding_keys(body):
    """Names listed by `enum CodingKeys: String, CodingKey`.

    Swift allows `case a, b, c` and also `case a = "custom"`, so split on commas
    and keep only the identifier before any `=`.
    """
    match = re.search(
        r"enum CodingKeys\s*:\s*String\s*,\s*CodingKey\s*\{(.*?)\n    \}", body, re.S
    )
    if not match:
        return None
    names = []
    for case_body in re.findall(r"case\s+([^\n]+)", match.group(1)):
        for part in case_body.split(","):
            identifier = part.split("=")[0].strip()
            identifier = re.sub(r"[^A-Za-z0-9_].*$", "", identifier)
            if identifier:
                names.append(identifier)
    return names


def main():
    problems = []
    for path in sorted(APP.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for name, body in type_bodies(text, "struct"):
            if "Codable" not in body.split("{", 1)[0] + " " and "Codable" not in text[max(0, text.find(name) - 120):text.find(name) + 40]:
                pass
            keys = coding_keys(body)
            if keys is None:
                continue
            props = stored_properties(body)
            missing = [p for p in props if p not in keys]
            has_encode = "func encode(to encoder" in body
            has_init = "init(from decoder" in body
            if missing and not (has_encode and has_init):
                problems.append(
                    "%s: %s -> CodingKeys missing %s (encode=%s init=%s)"
                    % (path.relative_to(ROOT), name, missing, has_encode, has_init)
                )
            elif missing:
                # Both halves are hand-written, so it compiles, but flag it so
                # nobody deletes the manual implementation later.
                problems.append(
                    "%s: %s -> CodingKeys missing %s (hand-written encode+init, OK but fragile)"
                    % (path.relative_to(ROOT), name, missing)
                )

    if problems:
        for problem in problems:
            print("!", problem)
        fatal = [p for p in problems if "fragile" not in p]
        print("\nfatal: %d, warnings: %d" % (len(fatal), len(problems) - len(fatal)))
        return 1 if fatal else 0
    print("all Codable types look consistent")
    return 0


if __name__ == "__main__":
    sys.exit(main())
