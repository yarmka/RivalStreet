#!/usr/bin/env python3
"""Compares rivalstreet_settings.html (reference) with the Godot settings screen: defaults, sections, rows (label, key, range, step, hint, choices).
Usage: python3 tools/check_settings_parity.py path/to/rivalstreet_settings.html [project_root]   -> prints a report, exit code 1 if a logic difference exists."""
import re, sys, os, json

ref_path = sys.argv[1]
root = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__), "..")
H = open(ref_path, encoding="utf8").read()
TABS = ["graphics", "audio", "controls", "game", "errors"]


def num(x):
    return round(float(x), 6)


# ---------------------------------------------------------------- reference
def ref_rows():
    i0 = H.index("const PAGES")
    body = H[i0:]
    pos = {}
    for t in TABS:
        m = re.search(r"\b%s:\[\s*\n?\[" % t, body)
        pos[t] = m.start() if m else None
    order = sorted((p, t) for t, p in pos.items() if p is not None)
    out = {t: [] for t in TABS}
    tok = re.compile(
        r"\[\s*'((?:[^'\\]|\\.)*)'\s*,\s*\[(?=\s*(?:sli|tgl|seg|\[))"
        r"|sli\('((?:[^'\\]|\\.)*)','(\w+)',([-\d.]+),([-\d.]+),([-\d.]+)(?:,'(\w*)')?(?:,'((?:[^'\\]|\\.)*)')?\)"
        r"|tgl\('((?:[^'\\]|\\.)*)','(\w+)'(?:,'((?:[^'\\]|\\.)*)')?\)"
        r"|seg\('((?:[^'\\]|\\.)*)','(\w+)',\[([^\]]*)\],\[([^\]]*)\](?:,'((?:[^'\\]|\\.)*)')?\)"
        r"|\[\s*'(perf|gpu|tests|errs|errlist|preset|about)'\s*\]")
    for idx, (p, t) in enumerate(order):
        end = order[idx + 1][0] if idx + 1 < len(order) else len(body)
        for m in tok.finditer(body[p:end]):
            g = m.groups()
            un = lambda s: (s or "").replace("\\'", "'")
            if g[0] is not None:
                out[t].append(("section", un(g[0])))
            elif g[1] is not None:
                out[t].append(("slider", un(g[1]), g[2], num(g[3]), num(g[4]), num(g[5]), un(g[7])))
            elif g[8] is not None:
                out[t].append(("toggle", un(g[8]), g[9], un(g[10])))
            elif g[11] is not None:
                labels = re.findall(r"'((?:[^'\\]|\\.)*)'", g[13])
                vals = [num(v) for v in g[14].split(",")]
                out[t].append(("seg", un(g[11]), g[12], tuple(un(x) for x in labels), tuple(vals), un(g[15])))
            elif g[16] is not None:
                out[t].append(("special", g[16]))
    return out


def ref_defaults():
    m = re.search(r"const D=\{(.*?)\};", H, re.S)
    d = {}
    for k, v in re.findall(r"(\w+):([^,}]+)", m.group(1)):
        d[k] = True if v == "true" else False if v == "false" else num(v)
    return d


# ---------------------------------------------------------------- project
def gd(path):
    return open(os.path.join(root, path), encoding="utf8").read()


def lit(s):
    return s.strip().strip('"')


def split_args(s):
    out, cur, depth, q = [], "", 0, False
    for ch in s:
        if ch == '"':
            q = not q
        if not q:
            if ch in "[(":
                depth += 1
            elif ch in "])":
                depth -= 1
            elif ch == "," and depth == 0:
                out.append(cur.strip())
                cur = ""
                continue
        cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def proj_rows():
    out = {t: [] for t in TABS}
    files = {"graphics": ["ui/settings/SettingsGraphics.gd"], "audio": ["ui/settings/SettingsPages.gd"],
             "controls": ["ui/settings/SettingsPages.gd"], "game": ["ui/settings/SettingsPages.gd"], "errors": ["ui/settings/SettingsPages.gd"]}
    fn = {"graphics": "_build_graphics_page", "audio": "_build_audio_page", "controls": "_build_controls_page",
          "game": "_build_game_page", "errors": "_build_errors_page"}
    helpers = ["_build_admin_section", "_build_update_section"]
    call = re.compile(r"^\s*(_section|_row_slider|_row_wave_slider|_row_toggle|_row_segment|_row_perf_record|_row_gpu_scan)\((.*)\)\s*$")
    for t in TABS:
        src = gd(files[t][0])
        m = re.search(r"func %s\(.*?\n(?=func |\Z)" % fn[t], src, re.S)
        body = m.group(0)
        if t == "game":
            for h in helpers:
                hm = re.search(r"func %s\(.*?\n(?=func |\Z)" % h, src, re.S)
                body = body.replace("\t%s(box)" % h, hm.group(0) if hm else "")
        for line in body.split("\n"):
            c = call.match(line)
            if not c:
                continue
            kind, args = c.group(1), split_args(c.group(2))
            if kind == "_section":
                out[t].append(("section", lit(args[1])))
            elif kind == "_row_slider":
                out[t].append(("slider", lit(args[1]), lit(args[2]), num(args[3]), num(args[4]), num(args[5]), lit(args[7]) if len(args) > 7 else ""))
            elif kind == "_row_wave_slider":
                out[t].append(("slider", lit(args[1]), lit(args[2]), 0.0, 1.0, 0.01, lit(args[3]) if len(args) > 3 else ""))
            elif kind == "_row_toggle":
                out[t].append(("toggle", lit(args[1]), lit(args[2]), lit(args[3]) if len(args) > 3 else ""))
            elif kind == "_row_segment":
                labels = tuple(re.findall(r'"([^"]*)"', args[3]))
                vals = tuple(num(v) for v in args[4].strip("[]").split(","))
                out[t].append(("seg", lit(args[1]), lit(args[2]), labels, vals, lit(args[5]) if len(args) > 5 else ""))
            else:
                out[t].append(("special", "perf" if "perf" in kind else "gpu"))
    return out


def proj_defaults():
    src = gd("ui/GameSettings.gd")
    m = re.search(r"DEFAULTS: Dictionary = \{(.*?)\n\}", src, re.S)
    d = {}
    for k, v in re.findall(r'"(\w+)":\s*([^,\n#]+)', m.group(1)):
        v = v.strip()
        if v in ("true", "false"):
            d[k] = v == "true"
        else:
            try:
                d[k] = num(v)
            except ValueError:
                pass
    return d


# ---------------------------------------------------------------- compare
issues, notes = [], []
R, P = ref_rows(), proj_rows()
for t in TABS:
    r = [x for x in R[t] if x[0] != "special" or x[1] in ("perf", "gpu")]
    p = P[t]
    # tests / errs / errlist / preset / about are structural rows covered by section 4/5 code, not compared here
    if t == "game":
        # admin + update sections exist only in the project (server state / updater) and are listed in the brief; about row is a plain row
        pass
    keys_r = [(x[0], x[1:]) for x in r]
    keys_p = [(x[0], x[1:]) for x in p]
    sr = [x for x in r if x[0] != "special"]
    sp = [x for x in p if x[0] != "special"]
    if t == "game":
        sp = [x for x in sp if len(x) < 3 or x[2] != "admin_kill_button"]
        sr = [x for x in sr if len(x) < 3 or x[2] != "admin_kill_button"]
    for i in range(max(len(sr), len(sp))):
        a = sr[i] if i < len(sr) else None
        b = sp[i] if i < len(sp) else None
        if a != b:
            issues.append("[%s] row %d differs\n    ref : %s\n    proj: %s" % (t, i, a, b))
dr, dp = ref_defaults(), proj_defaults()
for k, v in dr.items():
    if k == "preset":
        continue
    if k not in dp:
        issues.append("[defaults] %s missing in project (ref=%s)" % (k, v))
    elif dp[k] != v:
        issues.append("[defaults] %s: ref=%s proj=%s" % (k, v, dp[k]))
for k in dp:
    if k not in dr:
        notes.append("[defaults] %s exists only in the project (%s)" % (k, dp[k]))
print("rows compared:", {t: len(R[t]) for t in TABS})
print("== logic differences (%d) ==" % len(issues))
print("\n".join(issues) or "none")
print("== project-only items ==")
print("\n".join(notes) or "none")
sys.exit(1 if issues else 0)
