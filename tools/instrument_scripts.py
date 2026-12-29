#!/usr/bin/env python3
"""Real per-script timing. Wraps every top-level `func _process(...)` / `func _physics_process(...)` with a timer that reports to
ResourceTrace.pt1() (section [7] of the performance recording: ms per frame, calls per frame, average, worst call, per script).
The timers count ONLY while the performance recording is running (ResourceTrace.pm_on), but the wrapper itself costs a little, so use it only to
profile:   python3 tools/instrument_scripts.py <project_root>   ... record ... then   python3 tools/instrument_scripts.py <project_root> --undo
Skips: addons/, tools/, @tool scripts, boot/ResourceTrace.gd, inner classes, and any function that calls a bare super(...) (renaming would break it).
Line numbers in error messages shift by the wrapper's 8 lines until you undo. Safe to run twice."""
import hashlib, os, re, sys

FUNC = re.compile(r"^func (_process|_physics_process)\((.*?)\)\s*(->\s*void)?\s*:\s*(#.*)?$")
BARE_SUPER = re.compile(r"(?<![\w.])super\(")
WRAP = re.compile(r"func (_process|_physics_process)\([^\n]*# @rt\n(?:[^\n]*\n)*?[^\n]*# @rt-end\n\nfunc __rt_(?:process|physics_process)_[0-9a-f]{6}\(")

def names(params):
    out = []
    for part in params.split(","):
        m = re.match(r"\s*([A-Za-z_]\w*)", part)
        if m: out.append(m.group(1))
    return ", ".join(out)

def instrument(src, rel):
    if "# @rt" in src: return src, 0
    lines = src.split("\n")
    key = hashlib.md5(rel.encode()).hexdigest()[:6]
    out, i, n = [], 0, 0
    while i < len(lines):
        m = FUNC.match(lines[i])
        if not m:
            out.append(lines[i]); i += 1; continue
        j = i + 1                                   # the body: until the next line that starts at column 0 (not a comment / blank)
        while j < len(lines) and (lines[j] == "" or lines[j][0] in " \t#"): j += 1
        if any(BARE_SUPER.search(l) for l in lines[i + 1:j]):
            print("   skipped (bare super): %s %s" % (rel, m.group(1)))
            out.extend(lines[i:j]); i = j; continue
        fn, params = m.group(1), m.group(2)
        inner = "__rt_%s_%s" % (fn[1:], key)
        call = "%s(%s)" % (inner, names(params))
        out += ["func %s(%s) -> void:   # @rt" % (fn, params),
                "\tif not ResourceTrace.pm_on:",
                "\t\t" + call,
                "\t\treturn",
                "\tvar __t: int = Time.get_ticks_usec()",
                "\t" + call,
                "\tResourceTrace.pt1(&\"%s %s\", __t)   # @rt-end" % (rel.replace("\\", "/"), fn),
                ""]
        out.append(lines[i].replace("func %s(" % fn, "func %s(" % inner, 1))
        out.extend(lines[i + 1:j]); i = j; n += 1
    return "\n".join(out), n

def undo(src):
    def back(m): return "func %s(" % m.group(1)
    new, n = WRAP.subn(back, src)
    return new, n

def main():
    if len(sys.argv) < 2: sys.exit(__doc__)
    root, un = sys.argv[1], "--undo" in sys.argv
    total, files = 0, 0
    for d, dirs, fs in os.walk(root):
        dirs[:] = [x for x in dirs if x not in ("addons", "tools", ".git", ".godot")]
        for f in fs:
            if not f.endswith(".gd") or f == "ResourceTrace.gd": continue
            p = os.path.join(d, f)
            src = open(p, encoding="utf-8").read()
            if src.lstrip().startswith("@tool") or "\n@tool" in src[:200]: continue
            rel = os.path.relpath(p, root)
            new, n = undo(src) if un else instrument(src, rel)
            if n:
                open(p, "w", encoding="utf-8").write(new); total += n; files += 1
    print("%s %d functions in %d files" % ("restored" if un else "wrapped", total, files))
main()
