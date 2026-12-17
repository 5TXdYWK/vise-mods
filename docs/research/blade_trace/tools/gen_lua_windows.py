"""Emit the Lua TRACE_WINDOWS table (clip -> "a:b;c:d") from windows_raw.json."""
import json
import os

here = os.path.dirname(os.path.abspath(__file__))
raw = json.load(open(os.path.join(here, "..", "windows_raw.json")))
rows = []
for clip, v in raw.items():
    if v["trace"]:
        rows.append('        %s = "%s",' % (clip, v["trace_str"]))
out = os.path.join(here, "..", "trace_windows_lua.txt")
open(out, "w", encoding="utf-8").write("\n".join(rows) + "\n")
print("\n".join(rows[:4]))
print("... %d clips with trace windows" % len(rows))
