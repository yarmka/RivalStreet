#!/usr/bin/env python3
"""Fourth pass over area 1 (after area1_ends.py): a realistic airfield. 60 m runways, apron taxilanes and stands,
holding positions, gate numbers, and the empty land filled with the project's own buildings.
Coordinates are runway-local (u along the main runway, v towards the city). Safe to run again."""
import json, math, os
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "world", "maps", "rival", "area1")
path = os.path.join(R, "plan.json")
P = json.load(open(path))
a, b = P["runways"][0][0], P["runways"][0][1]
L = math.dist(a, b)
U = ((b[0] - a[0]) / L, (b[1] - a[1]) / L)
V = (-U[1], U[0])
DU = math.degrees(math.atan2(U[1], U[0]))
def W(u, v): return [round(a[0] + U[0] * u + V[0] * v, 1), round(a[1] + U[1] * u + V[1] * v, 1)]
def loc(p):
    d = (p[0] - a[0], p[1] - a[1])
    return (d[0] * U[0] + d[1] * U[1], d[0] * V[0] + d[1] * V[1])

# originals are kept once, so a second run starts from the same data
base = P.setdefault("before_airport", {k: P[k] for k in ("taxi", "roads", "paved", "cars")})
taxi, roads, paved, cars = (json.loads(json.dumps(base[k])) for k in ("taxi", "roads", "paved", "cars"))
lines, marks = [], []          # lines: [width, colour, points]   marks: [text, point, heading]
def line(col, w, *pts): lines.append([w, col, [W(*p) for p in pts]])
def arc(c, r, a0, a1): return [(c[0] + r * math.cos(math.radians(a0 + (a1 - a0) * i / 8)), c[1] + r * math.sin(math.radians(a0 + (a1 - a0) * i / 8))) for i in range(9)]

for r in P["runways"]:
    r[2] = 60.0

def rect(u0, v0, u1, v1): return [W(u0, v0), W(u1, v0), W(u1, v1), W(u0, v1)]

def apron_entry(u, lane, side):
    """A connector from the parallel taxiway (v=190) to the apron taxilane, curving into it (side = +1 east)."""
    taxi.append([23.0, [W(u, 190), W(u, 238)]])
    line("y", 0.5, (u, 190), (u, lane - 40), *arc((u + side * 40, lane - 40), 40, 180 if side > 0 else 0, 90))

# ── passenger apron: two entries, one taxilane, eight stands ──
LANE = 430
apron_entry(1470, LANE, 1)
apron_entry(2810, LANE, -1)
taxi.append([23.0, [W(2180, 190), W(2180, 238)]])
line("y", 0.5, (2180, 190), (2180, LANE))
line("y", 0.5, (1510, LANE), (2770, LANE))
gates = sorted(round(loc(p[0])[0]) for p in P["planes"] if abs(loc(p[0])[1] - 545) < 5)
for n, u in enumerate(gates):
    line("y", 0.5, *arc((u - 35, LANE + 35), 35, -90, 0), (u, 565))
    line("y", 1.0, (u - 6, 572), (u + 6, 572))                                        # stop bar
    line("r", 0.35, (u - 34, 500), (u - 34, 582))                                      # stand safety lines
    line("r", 0.35, (u + 34, 500), (u + 34, 582))
    marks.append([str(n + 1), W(u + 12, 442), round(DU + 90, 2)])
line("w", 0.3, (1440, 592), (2850, 592))                                                # service road along the terminal

# ── cargo apron ──
apron_entry(3180, 300, 1)
apron_entry(3740, 300, -1)
line("y", 0.5, (3220, 300), (3700, 300))
for u in (3250, 3450, 3650):
    line("y", 0.5, *arc((u - 30, 330), 30, -90, 0), (u, 405))
    line("y", 1.0, (u - 6, 424), (u + 6, 424))
    line("r", 0.35, (u - 34, 345), (u - 34, 440))
    line("r", 0.35, (u + 34, 345), (u + 34, 440))

# ── maintenance: a lead from the second runway's taxiway to every hangar door ──
for v in (760, 900, 1040, 1180, 1320, 1460, 1600):
    tu = 419 - 23 * (v - 190) / 2268
    line("y", 0.5, (tu, v - 35), *arc((tu + 35, v - 35), 35, 180, 90), (600, v))

# ── holding positions before the main runway ──
for t in base["taxi"]:
    p, q = loc(t[1][0]), loc(t[1][-1])
    if len(t[1]) == 2 and abs(p[0] - q[0]) < 8 and min(p[1], q[1]) < -150 and max(p[1], q[1]) > 150:
        for s in (-1, 1):
            for off, solid in ((75, True), (73.6, True), (70.8, False), (69.4, False)):
                if solid:
                    line("y", 0.5, (p[0] - 11, s * off), (p[0] + 11, s * off))
                else:
                    for k in range(8):
                        line("y", 0.5, (p[0] - 11 + k * 3, s * off), (p[0] - 9.2 + k * 3, s * off))

# ── streets of the new blocks ──
def road(w, *pts): roads.append([w, [W(*p) for p in pts], 0])
road(14, (1500, 1080), (1500, 1360), (2850, 1360), (2850, 1080))
for u in (1850, 2480):
    road(12, (u, 1080), (u, 1360))
road(14, (2960, 730), (2960, 910), (3960, 910), (3960, 730))
road(12, (3460, 730), (3460, 910))
road(12, (760, 470), (1250, 470), (1250, 640), (1360, 670))
for v in (920, 1250, 1420):
    road(12, (760, v), (1420, v))

# ── buildings ──
SIZE = {"Garage": (48.0, 37.5), "ChiRed": (28.7, 16.9), "ChiDark": (24.9, 17.7), "Rural_QuonsetHut_1": (9.4, 12.5),
        "Rural_WoodenBuilding_2": (14.2, 15.4), "Rural_StoreSmall_2": (10.2, 21.2), "Projects": (54.0, 18.0),
        "LM_Clinic2": (37.6, 18.6), "Filler_Housing": (18.5, 18.6), "Filler_Apartments2": (18.4, 20.6),
        "LM_Paramount1": (18.5, 21.4), "LM_Paramount7": (18.4, 18.4)}
poly = [loc(p) for p in P["poly"]]
fence = [loc(p) for p in P["fence"]]
def inside(q, pg):
    c = False
    for (x0, y0), (x1, y1) in zip(pg, pg[1:] + pg[:1]):
        if (y0 > q[1]) != (y1 > q[1]) and q[0] < x0 + (x1 - x0) * (q[1] - y0) / (y1 - y0):
            c = not c
    return c
segs = []                       # every road / taxiway in local coords with its half width
for r in roads + taxi:
    pts = [loc(p) for p in r[1]]
    segs += [(p, q, r[0] * 0.5) for p, q in zip(pts, pts[1:])]
taken = []
def free(u0, v0, u1, v1):
    if not all(inside(c, poly) and inside(c, fence) for c in ((u0 - 8, v0 - 8), (u1 + 8, v0 - 8), (u1 + 8, v1 + 8), (u0 - 8, v1 + 8))):
        return False
    for p, q, h in segs:
        n = int(math.dist(p, q) / 4) + 1
        for i in range(n + 1):
            x, y = p[0] + (q[0] - p[0]) * i / n, p[1] + (q[1] - p[1]) * i / n
            if u0 - h - 4 < x < u1 + h + 4 and v0 - h - 4 < y < v1 + h + 4:
                return False
    return all(u1 + 6 < x0 or u0 - 6 > x1 or v1 + 6 < y0 or v0 - 6 > y1 for x0, y0, x1, y1 in taken)
sites = []
def row(u0, u1, v, kinds, scale=1.0, gap=10.0):
    u, i = u0, 0
    while u < u1:
        k = kinds[i % len(kinds)]
        w, d = SIZE[k][0] * scale, SIZE[k][1] * scale
        box = (u, v - d / 2, u + w, v + d / 2)
        if box[2] <= u1 and free(*box):
            sites.append([k, W(u + w / 2, v), round(DU, 2), scale])
            taken.append(box)
            u += w + gap
            i += 1
        else:
            u += 8.0
def yard(u0, v0, u1, v1):
    if all(inside(c, poly) for c in ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
        paved.append(rect(u0, v0, u1, v1))

# airport business district and hotels, behind the car parks
row(1520, 2130, 1125, ["Garage"], 1.0, 16)
row(2170, 2830, 1125, ["Garage"], 1.0, 16)
for v in (1190, 1310):
    row(1520, 2130, v, ["Projects", "LM_Paramount1", "LM_Clinic2", "ChiRed", "LM_Paramount7"], 1.0, 14)
    row(2170, 2830, v, ["ChiDark", "Projects", "LM_Paramount7", "Filler_Apartments2", "LM_Clinic2"], 1.0, 14)
row(1520, 2130, 1250, ["Filler_Apartments2", "Filler_Housing", "LM_Paramount1"], 1.0, 22)
row(2170, 2830, 1250, ["LM_Paramount1", "ChiRed", "Filler_Housing"], 1.0, 22)
for v in (1430,):
    row(1520, 2830, v, ["ChiRed", "Filler_Housing", "LM_Paramount7", "ChiDark"], 1.0, 24)
# logistics and freight forwarders behind the cargo apron
for v in (790, 975, 1100):
    yard(2975, v - 36, 3945, v + 36)
    row(2990, 3440, v, ["Rural_StoreSmall_2", "Rural_QuonsetHut_1", "Rural_WoodenBuilding_2"], 2.4, 18)
    row(3485, 3940, v, ["Garage", "Rural_QuonsetHut_1", "Rural_StoreSmall_2"], 1.8, 22)
# maintenance workshops and airline support between the hangars and the terminal
for v in (800, 1000, 1160, 1330, 1520, 1680):
    row(790, 1400, v, ["Rural_QuonsetHut_1", "Rural_WoodenBuilding_2", "Rural_StoreSmall_2"], 2.6 if v < 1400 else 2.2, 24)
# ground service equipment and catering beside the apron
yard(790, 250, 1230, 455)
yard(790, 485, 1230, 625)
row(800, 1230, 300, ["Garage", "Rural_QuonsetHut_1", "Rural_QuonsetHut_1"], 1.2, 18)
row(800, 1230, 420, ["Rural_QuonsetHut_1", "Rural_StoreSmall_2"], 1.8, 14)
row(800, 1230, 555, ["Rural_WoodenBuilding_2", "Garage"], 1.3, 18)

# staff and rental car parks east of the freight blocks
for u, v, w, d in ((4060, 830, 150, 110), (3120, 1200, 260, 90)):
    if free(u - w / 2, v - d / 2, u + w / 2, v + d / 2):
        cars.append([W(u, v), w, d])

P.update(taxi=taxi, roads=roads, paved=paved, cars=cars, buildings=[], sites=sites, lines=lines, marks=marks,
         spawn=W(2060, 708))
json.dump(P, open(path, "w"), separators=(",", ":"))
print("gates", len(gates), "sites", len(sites), "lines", len(lines), "cars lots", len(cars))
