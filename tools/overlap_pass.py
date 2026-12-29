#!/usr/bin/env python3
"""Run after the three bake tools. Measures every footprint in world metres and removes whatever sits on
something else: buildings on buildings / streets / runways / viaduct ramps, props on carriageways,
and one area's things inside another area. `--check` only counts."""
import json, math, os, sys
from shapely.geometry import Polygon, LineString, Point
from shapely.ops import unary_union
from shapely.strtree import STRtree
from shapely.prepared import prep

R = os.path.join(os.path.dirname(__file__), "..", "world", "maps", "rival")
path = lambda a: os.path.join(R, "area%d" % a, "plan.json")
P = {a: json.load(open(path(a))) for a in (1, 2, 3)}
CHECK = "--check" in sys.argv

def rect(x, z, lu, lv, deg):
    c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    return Polygon([(x + c * i * lu / 2 - s * j * lv / 2, z + s * i * lu / 2 + c * j * lv / 2) for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))])

# ---- what can never be built on
runways = [LineString([a, b]).buffer(w / 2 + 8, cap_style=2) for a, b, w in P[1]["runways"]]
taxi = [LineString(l).buffer(w / 2 + 1) for w, l in P[1]["taxi"]]
air_only = unary_union(runways + taxi)
def low_deck_parts(d):
    w, pts = d
    return [LineString([p[:2], q[:2]]).buffer(w / 2 + 1) for p, q in zip(pts, pts[1:]) if min(p[2], q[2]) < 7.0]
ramps = unary_union([g for a in (2, 3) for d in P[a]["decks"] for g in low_deck_parts(d)])
decks_all = unary_union([LineString([p[:2] for p in pts]).buffer(w / 2 + 0.5) for a in (2, 3) for w, pts in P[a]["decks"]])
airport = Polygon(P[1]["poly"])
hard = unary_union([air_only, ramps])

stats = {}
def count(k, n): stats[k] = stats.get(k, 0) + n

# ---- streets: cut out whatever runs over a runway, a taxiway or (areas 2 and 3) into the airport
for a in (1, 2, 3):
    forbid = air_only if a == 1 else unary_union([air_only, airport])
    fp = prep(forbid)
    out = []
    for w, pts, big in [(r[0], r[1], r[2] if len(r) > 2 else 0) for r in P[a]["roads"]]:
        line = LineString(pts)
        if a == 1 or not fp.intersects(line):
            # airport service streets may cross a taxiway but never a runway
            bad = unary_union(runways) if a == 1 else forbid
        else:
            bad = forbid
        if line.intersects(bad):
            count("streets cut (area %d)" % a, 1)
            line = line.difference(bad.buffer(w / 2))
        for g in getattr(line, "geoms", [line]):
            if not g.is_empty and g.length > 12:
                out.append([w, [[round(x, 1), round(z, 1)] for x, z in g.coords], big])
    P[a]["roads"] = out

road_geo = {a: [LineString(r[1]).buffer(r[0] / 2 + 0.4) for r in P[a]["roads"]] for a in (1, 2, 3)}
roads = [g for a in road_geo for g in road_geo[a]]
road_tree = STRtree(roads)

accepted, cells = [], {}
def neighbours(f):
    x0, z0, x1, z1 = f.bounds
    return [(i, j) for i in range(int(x0 // 150), int(x1 // 150) + 1) for j in range(int(z0 // 150), int(z1 // 150) + 1)]
def overlaps_accepted(f):
    return any(f.intersection(g).area > 0.5 for k in neighbours(f) for g in cells.get(k, []))
def accept(f):
    for k in neighbours(f): cells.setdefault(k, []).append(f)
def on_road(f):
    return any(roads[i].intersection(f).area > 0.5 for i in road_tree.query(f))
hard_p = prep(hard); airport_p = prep(airport)

def keep(entries, shape, label, a, extra_bad=None):
    out = []
    for e in entries:
        f = shape(e)
        bad = hard_p.intersects(f) and hard.intersection(f).area > 0.5
        bad = bad or on_road(f) or overlaps_accepted(f) or (a != 1 and airport_p.intersects(f) and airport.intersection(f).area > 1)
        if extra_bad is not None: bad = bad or (extra_bad.intersects(f) and extra_bad.intersection(f).area > 0.5)
        if bad:
            count(label, 1)
        else:
            accept(f); out.append(e)
    return out

def brect(e): return rect(e[0], e[1], e[2], e[3], e[7])
def lrect(e): return rect(e[0], e[1], e[2], e[3], e[4])
# order = who wins: the project's own models first, then landmark blocks, then the rest
KIT = {"terminal": (300, 130), "tower": (14, 14), "hangars": (50, 100), "tanks": (30, 90), "firestation": (40, 35)}
for name, pos, deg, sc in P[1]["kit"]:
    w, d = KIT[name]
    accept(rect(pos[0], pos[1], w * sc * 0.8, d * sc * 0.8, deg))
for a in (2, 3):
    sp = []
    for e in P[a].get("special", []):
        f = rect(e[1], e[2], e[5] * 1.3, e[5] * 1.0, e[3])
        if on_road(f) or overlaps_accepted(f) or hard.intersection(f).area > 0.5:
            count("special models removed", 1)
        else:
            accept(f); sp.append(e)
    P[a]["special"] = sp
for a in (1, 2, 3):
    extra = decks_all if a != 1 else decks_all
    P[a]["buildings"] = keep(P[a]["buildings"], brect, "buildings (area %d)" % a, a, extra)
    if "models" in P[a]: P[a]["models"] = keep(P[a]["models"], brect if False else (lambda e: rect(e[0], e[1], e[2], e[3], e[4])), "model lots (area %d)" % a, a, extra)
    if "stacks" in P[a]: P[a]["stacks"] = keep(P[a]["stacks"], lambda e: rect(e[0], e[1], 12.2, 10.6, e[2]), "container stacks", a, extra)
    P[a]["lots"] = keep(P[a].get("lots", []), lrect, "empty lots (area %d)" % a, a)

# ---- small things: not inside a building, not on a carriageway or runway
solid_cells = cells
def inside(pt, r=0.6):
    p = Point(pt)
    return any(g.distance(p) < r for g in cells.get((int(pt[0] // 150), int(pt[1] // 150)), []))
tight = [LineString(r[1]).buffer(r[0] / 2 - 0.3) for a in (1, 2, 3) for r in P[a]["roads"]]
tight_tree = STRtree(tight)
def on_asphalt(pt): return any(tight[i].contains(Point(pt)) for i in tight_tree.query(Point(pt)))
run_p = prep(unary_union(runways))
for a in (1, 2, 3):
    for key, on_street_ok in (("trees", False), ("av_trees", False), ("lamps", False), ("signals", False), ("palms", False), ("parked", True), ("containers", False)):
        out = []
        for e in P[a].get(key, []):
            pt = (e[0], e[1])
            if inside(pt) or run_p.contains(Point(pt)) or (not on_street_ok and on_asphalt(pt)) or (a != 1 and airport_p.contains(Point(pt))):
                count(key, 1)
            else:
                out.append(e)
        if key in P[a]: P[a][key] = out
    planes = []
    for e in P[a].get("planes", []):
        if inside(e[0], 25.0): count("planes", 1)
        else: planes.append(e)
    if "planes" in P[a]: P[a]["planes"] = planes

total = sum(stats.values())
print("overlaps found:", total, stats)
if not CHECK:
    for a in (1, 2, 3): json.dump(P[a], open(path(a), "w"), separators=(",", ":"))
