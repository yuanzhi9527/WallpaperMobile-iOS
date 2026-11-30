"""Minimal .proto field dumper: prints field numbers for the messages we need.

Usage: python proto_fields.py <protofile> <MessageName> [...]
"""
import re
import sys

FIELD_RE = re.compile(
    r"^\s*(?:(repeated|optional|required)\s+)?([\w.]+)\s+(\w+)\s*=\s*(\d+)"
)


def load(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def messages(text):
    """Yield (name, body) for every `message X { ... }` with brace matching."""
    for m in re.finditer(r"\bmessage\s+(\w+)\s*\{", text):
        name = m.group(1)
        start = m.end() - 1
        depth = 0
        i = start
        while i < len(text):
            if text[i] == "{":
                depth += 1
            elif text[i] == "}":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        yield name, text[start + 1 : i]


def fields(body):
    out = []
    depth = 0
    for line in body.splitlines():
        stripped = line.strip()
        if stripped.startswith("//"):
            continue
        depth += line.count("{") - line.count("}")
        if depth > 0:
            continue
        m = FIELD_RE.match(line)
        if m:
            out.append((int(m.group(4)), m.group(2), m.group(3), m.group(1) or "optional"))
    return out


def main():
    path = sys.argv[1]
    wanted = sys.argv[2:]
    text = load(path)
    for name, body in messages(text):
        if wanted and name not in wanted:
            continue
        print(f"== {name}")
        for num, typ, fname, rule in sorted(fields(body)):
            print(f"  {num:>3} {rule:<8} {typ:<40} {fname}")


if __name__ == "__main__":
    main()