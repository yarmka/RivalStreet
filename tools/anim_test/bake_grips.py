#!/usr/bin/env python3
"""Collect GRIPFITJSON lines from AnimTest logs and write weapons/GripFitData.gd DATA table."""
import sys, json, re, glob
data = {}
import os
_src = open(sys.argv[1]).read()
_m = re.search(r"const DATA := (\{.*?\n\}|\{\})\n", _src, flags=re.S)
if _m:
    try: data = json.loads(_m.group(1))
    except Exception: data = {}
for f in sys.argv[2:]:
    for line in open(f, errors="ignore"):
        m = re.match(r"GRIPFITJSON (\S+) (\{.*\})\s*$", line)
        if m:
            data[m.group(1)] = json.loads(m.group(2))
path = sys.argv[1]
src = open(path).read()
body = json.dumps(data, indent=1).replace("null", "null")
src = re.sub(r"const DATA := \{.*?\n\}\n|const DATA := \{\}\n", "const DATA := " + body + "\n", src, count=1, flags=re.S)
open(path, "w").write(src)
print("baked:", sorted(data))
