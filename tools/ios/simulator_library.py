#!/usr/bin/env python3
import struct
import sys

DEVICE = 2
SIMULATOR = 7
BUILD_VERSION = 0x32
MINIMUM_IPHONE = 0x25


def members(data):
    if data[:8] != b"!<arch>\n":
        raise SystemExit("not a thin static library")
    at = 8
    while at + 60 <= len(data):
        head = data[at:at + 60]
        size = int(head[48:58])
        body = data[at + 60:at + 60 + size]
        name = head[:16].rstrip()
        if name.startswith(b"#1/"):
            length = int(name[3:])
            name = body[:length].rstrip(b"\0")
            body = body[length:]
        yield name.rstrip(b"/").decode(), body
        at += 60 + size + (size & 1)


def retag(body):
    body = bytearray(body)
    if body[:4] != b"\xcf\xfa\xed\xfe":
        return bytes(body), 0
    count = struct.unpack_from("<I", body, 16)[0]
    at = 32
    changed = 0
    for _ in range(count):
        command, size = struct.unpack_from("<II", body, at)
        if command == BUILD_VERSION and struct.unpack_from("<I", body, at + 8)[0] == DEVICE:
            struct.pack_into("<I", body, at + 8, SIMULATOR)
            changed += 1
        elif command == MINIMUM_IPHONE:
            raise SystemExit("object uses the old version command")
        at += size
    return bytes(body), changed


def pack(name, body):
    text = name.encode()
    text += b"\0" * (1 + (3 - len(text)) % 8)
    pad = -len(body) % 8
    size = len(text) + len(body) + pad
    head = b"%-16s%-12s%-6s%-6s%-8s%-10d`\n" % (b"#1/%d" % len(text), b"0", b"0", b"0", b"100644", size)
    return head + text + body + b"\0" * pad


def main():
    source, target, *dropped = sys.argv[1:]
    with open(source, "rb") as f:
        data = f.read()
    missing = set(dropped)
    total = 0
    with open(target, "wb") as out:
        out.write(b"!<arch>\n")
        for name, body in members(data):
            if name.startswith("__.SYMDEF") or name in ("", "/"):
                continue
            stem = name.split(".")[0]
            if stem in dropped:
                missing.discard(stem)
                continue
            body, changed = retag(body)
            total += changed
            out.write(pack(name, body))
    if missing or total == 0:
        raise SystemExit("unexpected library contents: %s, %d objects changed" % (sorted(missing), total))
    print("%d objects marked for the simulator" % total)


main()
