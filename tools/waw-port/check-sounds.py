"""Compare the PCM WAVs the H1 dump wrote with the T4 source WAVs (WAW-PILOT-1-10).

For every file under <dump>/loaded_sound: read the fmt chunk (format, channels, rate, bits) and the
data chunk length, and compare with the WaW source of the same relative path under <t4>/sound.
"""
import argparse
import io
import os
import struct
import sys


def read_wav(path):
    data = io.open(path, "rb").read()
    if len(data) < 44 or data[0:4] != b"RIFF" or data[8:12] != b"WAVE":
        return None
    fmt = None
    payload = None
    at = 12
    while at + 8 <= len(data):
        chunk_id = data[at:at + 4]
        size = struct.unpack("<I", data[at + 4:at + 8])[0]
        body = data[at + 8:at + 8 + size]
        if chunk_id == b"fmt " and len(body) >= 16:
            tag, channels, rate, _byte_rate, _block, bits = struct.unpack("<HHIIHH", body[:16])
            fmt = (tag, channels, rate, bits)
        elif chunk_id == b"data":
            payload = size
        at += 8 + size + (size & 1)
    if fmt is None:
        return None
    return {"format": fmt[0], "channels": fmt[1], "rate": fmt[2], "bits": fmt[3], "data": payload}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dump", required=True, help="H1 dump folder (has loaded_sound)")
    ap.add_argument("--t4", required=True, help="OAT dump of the T4 zone (has sound)")
    args = ap.parse_args()

    root = os.path.join(args.dump, "loaded_sound")
    checked = 0
    problems = []
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            if not name.lower().endswith(".wav"):
                continue
            out_path = os.path.join(dirpath, name)
            rel = os.path.relpath(out_path, root).replace("\\", "/")
            src_path = os.path.join(args.t4, "sound", rel)
            out = read_wav(out_path)
            if not os.path.isfile(src_path):
                problems.append("%s: no T4 source at %s" % (rel, src_path))
                continue
            src = read_wav(src_path)
            if src is None or out is None:
                problems.append("%s: unreadable WAV (source %s, output %s)" % (rel, src is not None, out is not None))
                continue
            checked += 1
            if (src["format"], src["channels"], src["rate"], src["bits"]) != (
                    out["format"], out["channels"], out["rate"], out["bits"]):
                problems.append("%s: format %s -> %s" % (rel, src, out))
            elif src["data"] != out["data"]:
                problems.append("%s: data length %s -> %s" % (rel, src["data"], out["data"]))

    print("%d loaded sounds compared, %d problems" % (checked, len(problems)))
    for problem in problems[:12]:
        print("  " + problem)
    return 0 if not problems else 2


if __name__ == "__main__":
    sys.exit(main())
