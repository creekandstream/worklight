#!/usr/bin/env python3
"""Fail when the app version is written anywhere except scripts/Info.plist.

scripts/Info.plist owns CFBundleShortVersionString and CFBundleVersion. The
built bundle copies it, and the Swift code reads it from Bundle.main.
"""
import plistlib
import re
import subprocess
import sys
from pathlib import Path

SOURCE = "scripts/Info.plist"
FIX = f"read it from {SOURCE} (Swift: Bundle.main CFBundleShortVersionString) instead of writing it again"
LITERAL_VERSION = re.compile(r'"\d+\.\d+(?:\.\d+)?"')
PROOF_VERSION = re.compile(r'\bversion=\d+\.\d+')
PROOF_BUILD = re.compile(r"CFBundleVersion'\s*\"\$info\"\)\s*==\s*\d")


def plist_value(path, key):
    return str(plistlib.loads(Path(path).read_bytes()).get(key, ""))


def main():
    root = Path(__file__).resolve().parent.parent
    version = plist_value(root / SOURCE, "CFBundleShortVersionString")
    build = plist_value(root / SOURCE, "CFBundleVersion")
    problems = []
    if not re.fullmatch(r"\d+\.\d+(\.\d+)?", version) or not build.isdigit():
        problems.append(f"{SOURCE}: CFBundleShortVersionString={version!r} CFBundleVersion={build!r} must be a dotted version and an integer build")

    bundle = Path(sys.argv[1]) / "Contents/Info.plist" if len(sys.argv) > 1 else None
    if bundle is not None and bundle.exists():
        for key, want in (("CFBundleShortVersionString", version), ("CFBundleVersion", build)):
            got = plist_value(bundle, key)
            if got != want:
                problems.append(f"{bundle}: {key} is {got}, {SOURCE} says {want}; rebuild with scripts/build-app.sh")

    files = subprocess.run(["git", "ls-files", "-z"], cwd=root, check=True, capture_output=True).stdout.decode().split("\0")
    for name in files:
        path = root / name
        if name == SOURCE or not path.is_file():
            continue
        try:
            lines = path.read_text(encoding="utf-8").splitlines()
        except (UnicodeDecodeError, OSError):
            continue
        for number, line in enumerate(lines, 1):
            if name.startswith("Sources/") and f'"{version}"' in line:
                problems.append(f"{name}:{number}: hard-coded app version {version}; {FIX}")
            elif name.startswith("Sources/") and LITERAL_VERSION.search(line) and re.search(r'\?\?\s*"\d|version"\s*:\s*"\d', line):
                problems.append(f"{name}:{number}: hard-coded version fallback or clientInfo version; {FIX}")
            if name.endswith(".sh") and (PROOF_VERSION.search(line) or PROOF_BUILD.search(line)):
                problems.append(f"{name}:{number}: hard-coded expected version or build; compare against {SOURCE} instead")

    for problem in problems:
        print(problem)
    if problems:
        return 1
    print(f"Version {version} (build {build}) is defined only in {SOURCE}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
