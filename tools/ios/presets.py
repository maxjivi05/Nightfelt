import re
import sys

path, kind, team = sys.argv[1:]
with open(path) as f:
    parts = re.split(r"(?m)^(?=\[preset\.\d+\]$)", f.read())
found = [i for i, part in enumerate(parts) if '\nname="iOS"\n' in part]
if len(found) != 1:
    raise SystemExit("expected one iOS preset")
part = parts[found[0]].replace("TEAMID0000", team)
if kind == "simulator":
    part, count = re.subn(r'(?m)^exclude_filter="dev/\*,', 'exclude_filter="', part)
    if count != 1:
        raise SystemExit("the iOS preset does not leave out dev/*")
parts[found[0]] = part
with open(path, "w") as f:
    f.write("".join(parts))
