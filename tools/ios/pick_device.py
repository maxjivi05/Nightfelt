import json
import re
import sys

found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if version:
        for device in devices:
            if device["name"].startswith(sys.argv[1]):
                found.append((int(version[1]), int(version[2]), device["name"] == sys.argv[1], device["udid"]))
if not found:
    raise SystemExit("no simulator named " + sys.argv[1])
print(max(found)[3])
