import plistlib
import sys

with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
for key in [k for k, v in info.items() if k.endswith("UsageDescription") and not v]:
    del info[key]
info["CFBundleSignature"] = "????"
with open(sys.argv[1], "wb") as f:
    plistlib.dump(info, f)
