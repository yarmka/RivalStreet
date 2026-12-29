#!/usr/bin/env python3
"""Wraps every top-level function with DeepTrace. Run on a COPY of the project: python3 tools/deep_trace.py <root>
Skips coroutines (await), bare super(), engine hooks, multi-line signatures, monitors."""
import hashlib, os, re, sys
HEAD = re.compile(r"^(static )?func (\w+)\((.*)\)\s*(?:->\s*([\w\.\[\], ]+?))?\s*:\s*(?:#.*)?$")
TOP = re.compile(r"^(static |func |var |const |signal |enum |class |class_name |extends |@)")
SKIP_FN = {"_init", "_static_init", "_get", "_set", "_get_property_list", "_notification"}
SKIP_FILE = {"DeepTrace.gd", "ResourceTrace.gd", "GameMonitor.gd", "ErrorLog.gd", "PerfCensus.gd"}
def params(s):
    out, depth, cur = [], 0, ""
    for ch in s + ",":
        depth += ch in "([{"
        depth -= ch in ")]}"
        if ch == "," and depth == 0:
            m = re.match(r"\s*(\w+)", cur)
            if m: out.append(m.group(1))
            cur = ""
        else: cur += ch
    return ", ".join(out)
root, total = sys.argv[1], 0
for d, dirs, files in os.walk(root):
    dirs[:] = [x for x in dirs if x not in ("addons", "tools", ".godot", "perf")]
    for f in files:
        if not f.endswith(".gd") or f in SKIP_FILE: continue
        p = os.path.join(d, f); src = open(p, encoding="utf-8", newline="").read()
        if "__dt_" in src or "@tool" in src[:200]: continue
        nl = "\r\n" if "\r\n" in src else "\n"
        L = src.split(nl); rel = os.path.relpath(p, root); key = hashlib.md5(rel.encode()).hexdigest()[:5]
        out, n = [], 0
        for i, line in enumerate(L):
            m = HEAD.match(line)
            if not m or m[2] in SKIP_FN: out.append(line); continue
            j = i + 1
            while j < len(L) and not TOP.match(L[j]): j += 1
            body = "\n".join(re.sub(r"#.*", "", x) for x in L[i + 1:j])
            if re.search(r"\bawait\b|(?<![\w.])super\(", body): out.append(line); continue
            static, name, ps, ret = m[1] or "", m[2], m[3], m[4]
            inner = "__dt_%s_%s" % (name, key); call = "%s(%s)" % (inner, params(ps))
            out += [line.split("#")[0].rstrip() if "#" not in ps else line,
                    '\tvar __k: bool = __DT.enter("%s:%s")' % (f[:-3], name)]
            if ret == "void": out += ["\t" + call, "\t__DT.leave(__k)"]
            else: out += ["\tvar __r = " + call, "\t__DT.leave(__k)", "\treturn __r"]
            out += ["", line.replace("func %s(" % name, "func %s(" % inner, 1)]
            n += 1
        if n:
            # subclasses inherit the constant, so declare it once per file under a unique name
            tag = "__DT_" + key
            text = nl.join(out).replace("__DT.", tag + ".")
            text = text.rstrip() + nl + nl + 'const %s = preload("res://boot/DeepTrace.gd")' % tag + nl
            open(p, "w", encoding="utf-8", newline="").write(text); total += n
print("wrapped", total)
