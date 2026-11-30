"""Picks an available iPhone simulator and prints its name.

Used by CI because runner images change device models between Xcode releases;
hard-coding "iPhone 16" breaks as soon as the image ships "iPhone 17".

    python3 Tools/pick_simulator.py            # prints the preferred iPhone name
    python3 Tools/pick_simulator.py --list     # prints all candidates

Exits with status 1 when no iPhone simulator is available at all, so the
workflow can skip the test job instead of failing it.
"""

import json
import re
import subprocess
import sys


def candidates():
    try:
        completed = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            capture_output=True,
            text=True,
            timeout=120,
        )
    except (OSError, subprocess.SubprocessError) as error:
        print("xcrun unavailable: %s" % error, file=sys.stderr)
        return []

    if completed.returncode != 0:
        print(completed.stderr.strip() or "simctl failed", file=sys.stderr)
        return []

    try:
        devices = json.loads(completed.stdout).get("devices", {})
    except ValueError:
        print("cannot parse simctl output", file=sys.stderr)
        return []

    names = set()
    for entries in devices.values():
        for entry in entries:
            name = entry.get("name", "")
            if name.startswith("iPhone"):
                names.add(name)
    return sorted(names)


def rank(name):
    """Newest generation first; prefer the plain model over Pro/Pro Max."""
    match = re.search(r"iPhone\s+(\d+)", name)
    generation = int(match.group(1)) if match else 0
    premium = any(word in name for word in ("Pro", "Plus", "Max", "mini", "SE"))
    return (generation, 0 if premium else 1, name)


def main():
    names = candidates()
    if "--list" in sys.argv:
        print("\n".join(names) if names else "(none)")
        return 0 if names else 1
    if not names:
        print("no iPhone simulator available", file=sys.stderr)
        return 1
    print(max(names, key=rank))
    return 0


if __name__ == "__main__":
    sys.exit(main())
