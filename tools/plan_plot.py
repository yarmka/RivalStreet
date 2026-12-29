#!/usr/bin/env python3
"""Dev tool: draws the street plans written by tools/plan_dump.gd. python3 tools/plan_plot.py plans.json out_prefix [zoom]"""
import json, math, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

data = json.load(open(sys.argv[1]))
prefix = sys.argv[2]
zoom = float(sys.argv[3]) if len(sys.argv) > 3 else 0.0
LW = {0: 2.6, 1: 1.9, 2: 1.0, 3: 0.8, 4: 1.6, 5: 0.9}
COL = {0: "#b5301f", 1: "#d98a1f", 2: "#333333", 3: "#3a6ea5", 4: "#7a4fa0", 5: "#2f8f4e"}
for pl in data:
    fig, ax = plt.subplots(figsize=(11, 11), dpi=110)
    for e in pl["edges"]:
        p = e["p"]
        xs = p[0::2]; zs = p[1::2]
        ax.plot(xs, zs, color=COL[e["c"]], lw=LW[e["c"]], solid_capstyle="round")
    cx, cz = pl["c"]
    n = len(pl["outline"])
    ox = [cx + pl["outline"][k % n] * math.cos(2 * math.pi * (k % n) / n) for k in range(n + 1)]
    oz = [cz + pl["outline"][k % n] * math.sin(2 * math.pi * (k % n) / n) for k in range(n + 1)]
    ax.plot(ox, oz, "g--", lw=0.8)
    for g in pl["gates"]:
        ax.plot(g[0], g[1], "o", color="red", ms=8)
        ax.arrow(g[0], g[1], g[2] * 120, g[3] * 120, color="red", head_width=30)
    for p in pl["parks"]:
        ax.add_patch(plt.Circle((p[0], p[1]), p[2], color="#6cbf6c", alpha=0.5))
    for s in pl["sats"]:
        ax.add_patch(plt.Circle((s[0], s[1]), s[2], color="#9b6bd6", alpha=0.25))
    deg = {1: ("o", "#c00", 3), 3: ("s", "#080", 3), 4: ("D", "#00a", 3)}
    for nd in pl["nodes"]:
        if nd[2] in deg:
            m, c, s = deg[nd[2]]
            ax.plot(nd[0], nd[1], m, color=c, ms=s * 0.7, alpha=0.8)
    if pl.get("airport"):
        ax.plot(pl["airport"][0], pl["airport"][1], "*", color="blue", ms=16)
    ax.set_aspect("equal")
    ax.invert_yaxis()
    ax.set_title("%s  edges=%d nodes=%d  (red=arterial orange=collector black=local blue=cul-de-sac purple=link)" % (pl["name"], len(pl["edges"]), len(pl["nodes"])), fontsize=8)
    if zoom > 0:
        ax.set_xlim(cx - zoom, cx + zoom); ax.set_ylim(cz + zoom, cz - zoom)
    fig.savefig("%s_%d.png" % (prefix, pl["i"]), bbox_inches="tight")
    plt.close(fig)
    print("saved", "%s_%d.png" % (prefix, pl["i"]))
