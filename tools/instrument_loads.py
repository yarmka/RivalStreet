#!/usr/bin/env python3
"""Swaps every runtime `load(` for `ResourceTrace.load_res(` and ResourceLoader.load_threaded_request/get for ResourceTrace.threaded_request/get (same result, but the load is recorded: from disk or cache, ms, MB, who called it).
Usage:  python3 tools/instrument_loads.py <project_root> [--undo]
Skips: addons/, tools/, @tool scripts, boot/ResourceTrace.gd, text inside strings and comments, `.load(` of other objects, preload() / ResourceLoader.load.
Safe to run twice. --undo puts plain load( back."""
import os, re, sys

PAIRS = [("load(", "ResourceTrace.load_res("),
         ("ResourceLoader.load_threaded_request(", "ResourceTrace.threaded_request("),
         ("ResourceLoader.load_threaded_get(", "ResourceTrace.threaded_get(")]
def scan(line, undo):
    out, i, q, n = [], 0, None, 0
    while i < len(line):
        c = line[i]
        if q:
            out.append(c)
            if c == "\\": out.append(line[i+1:i+2]); i += 1
            elif c == q: q = None
            i += 1; continue
        if c == "#": out.append(line[i:]); break
        if c in "\"'": q = c; out.append(c); i += 1; continue
        hit = False
        for old, new in PAIRS:
            a, b = (new, old) if undo else (old, new)
            if line.startswith(a, i):
                prev = line[i-1] if i > 0 else " "
                if undo or not (prev.isalnum() or prev in "_."):
                    out.append(b); i += len(a); n += 1; hit = True; break
        if hit: continue
        out.append(c); i += 1
    return "".join(out), n

def main():
    if len(sys.argv) < 2: sys.exit(__doc__)
    root, undo = sys.argv[1], "--undo" in sys.argv
    total, files = 0, []
    for d, dirs, fs in os.walk(root):
        dirs[:] = [x for x in dirs if x not in ("addons", "tools", ".git", ".godot")]
        for f in fs:
            if not f.endswith(".gd") or f == "ResourceTrace.gd": continue
            p = os.path.join(d, f)
            src = open(p, encoding="utf-8").read()
            if src.lstrip().startswith("@tool") or "\n@tool" in src[:200]: continue
            lines, cnt = src.split("\n"), 0
            for k, ln in enumerate(lines):
                new, n = scan(ln, undo)
                if n: lines[k] = new; cnt += n
            if cnt:
                open(p, "w", encoding="utf-8").write("\n".join(lines))
                files.append((os.path.relpath(p, root), cnt)); total += cnt
    for f, c in sorted(files): print("%3d  %s" % (c, f))
    print("TOTAL %d replacements in %d files" % (total, len(files)))
main()
