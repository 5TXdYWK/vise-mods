"""Trim the regenerated raw cent_powerattackloop1.vian to the production 100-frame loop=1 form.

Scratch-only: reads/writes _work/root_motion/out_centurion. The source clip has no animmotion
samples, so the converter writes a v3 one-shot 763-frame clip; this applies the same trim as
_work/centurion/work/make_loop_clip.py (frames=100, loop=1, loop_start=0) and verifies the
result is byte-identical to the existing production prototype.
"""
import hashlib
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
RAW = os.path.join(ROOT, "_work", "root_motion", "out_centurion", "cent_powerattackloop1.vian")
PROD = os.path.join(ROOT, "_work", "centurion", "out", "cent_powerattackloop1.vian")
PROTO_RAW = os.path.join(ROOT, "_work", "centurion", "work", "raw", "cent_powerattackloop1_raw763.vian")


def main():
    b = open(RAW, "rb").read()
    version, fps, frames, nb, loop, loop_start, flags = struct.unpack_from("<IfIIIII", b, 4)
    assert b[:4] == b"VIAN" and version == 3, (version,)
    assert frames == 763, frames
    hdr = 32 + 36 + nb * 32
    stride = 12 + nb * 16
    body = b[hdr:]
    assert len(body) == frames * stride, (len(body), frames * stride)
    print("raw:", os.path.basename(RAW), version, fps, frames, nb, loop, loop_start, flags,
          "md5", hashlib.md5(b).hexdigest())
    if os.path.isfile(PROTO_RAW):
        print("raw matches existing scratch raw763:", b == open(PROTO_RAW, "rb").read())
    n = 100
    out = bytearray(b[:hdr])
    struct.pack_into("<IfIIIII", out, 4, version, fps, n, nb, 1, 0, flags)
    out += body[: n * stride]
    assert len(out) == hdr + n * stride
    open(RAW, "wb").write(out)
    prod = open(PROD, "rb").read()
    print("trimmed:", os.path.basename(RAW), "frames", n, "loop", 1, "md5", hashlib.md5(out).hexdigest(),
          "bytes", len(out), "identical_to_production_out:", bytes(out) == prod)


if __name__ == "__main__":
    main()
