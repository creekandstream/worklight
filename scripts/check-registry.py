import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
tests = root / "Tests/WorklightCoreTests"
registry = tests / "Registry.swift"
registered = "\n".join(l for l in registry.read_text().splitlines() if not l.lstrip().startswith("//"))

problems = []
for path in sorted(tests.glob("*.swift")):
    if path in (registry, tests / "WorklightTests.swift"):
        continue
    in_checks = False
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if line.startswith("struct Checks"):
            in_checks = True
        elif line == "}":
            in_checks = False
        top_level = re.match(r"func (check\w+)\(\)", line)
        member = in_checks and re.match(r"    static func (\w+)\(\)", line)
        if top_level:
            symbol = top_level.group(1)
        elif member:
            symbol = "Checks." + member.group(1)
        else:
            continue
        if not re.search(rf"(?<![\w.]){re.escape(symbol)}\b", registered):
            problems.append(f"{path.relative_to(root)}:{number} defines {symbol}, which is not registered. "
                            f"Add a RegisteredCheck for it to allChecks in {registry.relative_to(root)}.")

for problem in problems:
    print(problem, file=sys.stderr)
sys.exit(1 if problems else 0)
