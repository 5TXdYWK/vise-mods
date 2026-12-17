"""Generate integration patches (production <- proto) with clean repo-relative headers.

Runs git diff in binary mode so CRLF/LF line endings stay byte-identical to the target file
(production vi_katana.luau is CRLF, plugin.cpp is LF); `git apply -p1` then applies cleanly
without --ignore-whitespace.
"""
import os
import subprocess

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
os.chdir(ROOT)
PATCHES = os.path.join("_work", "blade_trace", "patches")
os.makedirs(PATCHES, exist_ok=True)

JOBS = [
    ("VI-Katana/scripts/vi_katana.luau", "_work/blade_trace/proto/controller/scripts/vi_katana.luau",
     os.path.join(PATCHES, "controller.patch")),
    ("VI-Katana/src/plugin.cpp", "_work/blade_trace/proto/plugin/src/plugin.cpp",
     os.path.join(PATCHES, "plugin.patch")),
]
for prod, proto, out in JOBS:
    r = subprocess.run(["git", "diff", "--no-index", "--unified=3", "--", prod, proto], capture_output=True)
    diff = r.stdout
    proto_posix = proto.replace("\\", "/").encode()
    prod_posix = prod.replace("\\", "/").encode()
    diff = diff.replace(b"b/" + proto_posix, b"b/" + prod_posix)
    open(out, "wb").write(diff)
    print(out, len(diff.splitlines()), "lines", "crlf=", diff.count(b"\r\n"))
