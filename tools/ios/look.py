import os
import struct
import subprocess
import sys
import tempfile

blank = 0
for path in sys.argv[1:]:
    with tempfile.TemporaryDirectory() as folder:
        small = os.path.join(folder, "small.bmp")
        subprocess.run(["sips", "-z", "96", "96", "-s", "format", "bmp", path, "--out", small], check=True, stdout=subprocess.DEVNULL)
        with open(small, "rb") as f:
            data = f.read()
    start = struct.unpack_from("<I", data, 10)[0]
    step = struct.unpack_from("<H", data, 28)[0] // 8
    colors = len({bytes(c >> 3 for c in data[i:i + 3]) for i in range(start, len(data) - 3, step)})
    name = os.path.basename(path)
    print("%s has %d colors" % (name, colors))
    if colors < 40 and name != "launch.png":
        blank += 1
sys.exit(1 if blank else 0)
