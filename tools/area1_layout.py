#!/usr/bin/env python3
"""Third pass over area 1 (after area1_bake.py and area1_models.py): a logical airport layout between the two
runways. Coordinates are runway-local: u along the main runway from its north end, v away from it to the city.
Runways, taxiways, highway, service loops, forest and residential unit are not touched. Safe to run again."""
import json, math, os
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
g = {"__file__": os.path.join(HERE, "area1_bake.py")}
exec(open(g["__file__"]).read().split("POLY = [")[0], g)
R, tx = g["R"], g["tx"]
path = os.path.join(R, "area1", "plan.json")
P = json.load(open(path))
a, b = P["runways"][0][0], P["runways"][0][1]
L = math.dist(a, b)
U = ((b[0] - a[0]) / L, (b[1] - a[1]) / L)
V = (-U[1], U[0])
DU = math.degrees(math.atan2(U[1], U[0]))
def W(u, v): return [round(a[0] + U[0] * u + V[0] * v, 1), round(a[1] + U[1] * u + V[1] * v, 1)]
def poly(u0, v0, u1, v1): return [W(u0, v0), W(u1, v0), W(u1, v1), W(u0, v1)]
def road(w, *pts): return [w, [W(*p) for p in pts], 0]
def kit(name, u, v, turn, s=1.0): return [name, W(u, v), round(DU + turn, 2), s]
def block(u, v, lu, lv, h, turn=0.0): return W(u, v) + [lu, lv, h, "office", 0, round(DU + turn, 2)]
HDG_V = round(DU + 90, 2)          # plane nose towards the terminal / away from the main runway

# 1. one passenger terminal (jet bridges face the main runway), its apron and 8 gates
pieces = [1705, 1995, 2285, 2575]
kits = [kit("terminal", u, 640, 0) for u in pieces]
gates = [u + off for u in pieces for off in (-76, 44)]
planes = [[W(u, 545), HDG_V] for u in gates]
paved = [poly(1420, 235, 2860, 600), poly(1420, 600, 2900, 1140)]
# 2. landside: kerb road, parking, garages, one entrance from the city
roads = [road(22, (1450, 730), (2900, 730)), road(14, (1500, 1080), (2850, 1080)),
         road(14, (1500, 730), (1500, 1080)), road(14, (2850, 730), (2850, 1080)),
         road(28, (2150, 730), (2150, 1720))]
cars = [[W(1840, 905), 500, 230], [W(2460, 905), 500, 230]]
blocks = [block(u, 1180, 48, 38, 17) for u in (1680, 1760, 1840, 2450, 2530, 2610)]
# 4. tower beside the apron, fire station on the main runway's side, both with road access
kits += [kit("tower", 1360, 650, 0), kit("firestation", 3000, 340, 180, 1.6)]
paved += [poly(1300, 590, 1420, 720), poly(2940, 235, 3060, 390)]
roads += [road(10, (1360, 670), (1500, 730)), road(12, (3000, 360), (3000, 640))]
# cargo (south-east) and 5. fuel farm alone at the far end
kits += [kit("hangars", u, 600, 180) for u in (3200, 3300, 3400, 3500, 3600, 3700)]
paved += [poly(3140, 235, 3780, 650)]
planes += [[W(u, 390), HDG_V] for u in (3250, 3450, 3650)]
kits += [kit("tanks", 4150, 420, 0), kit("tanks", 4250, 420, 0)]
paved += [poly(4090, 370, 4310, 500)]
roads += [road(14, (2850, 730), (4150, 730), (4150, 470))]
# 3. maintenance hangars on the second runway's taxiway, doors facing it
kits += [kit("hangars", 660, v, 90) for v in (760, 900, 1040, 1180, 1320, 1460, 1600)]
paved += [poly(395, 700, 720, 1660)]
# 6. a few service spines instead of a street grid
roads += [road(16, (760, 640), (760, 1800)), road(14, (760, 1080), (1500, 1080))]
for v in (760, 860, 960, 1200, 1300, 1400, 1500, 1600):
    blocks += [block(u, v, 46, 26, 9) for u in (830, 900, 970, 1040, 1110)]
for u in (3200, 3300, 3400, 3500, 3600):
    blocks += [block(u, v, 46, 26, 9) for v in (800, 900) ]
# link to the residential unit: round the near end of the second runway, never across a runway
end = P["home"]["link"][-1]
rel = (end[0] - a[0], end[1] - a[1])
eu, ev = rel[0] * U[0] + rel[1] * U[1], rel[0] * V[0] + rel[1] * V[1]
roads += [road(14, (eu, ev), (-120, 330), (700, 330), (760, 640))]
# 7. fence along the city edge (v of the first city building per u), so no city block is inside the airport
edge = [(-51, 2600), (250, 2440), (500, 2330), (750, 2230), (1000, 2120), (1500, 1940), (2000, 1780),
        (2500, 1630), (3000, 1470), (3500, 1260), (4000, 980), (4300, 900), (4713, 690)]
top = [W(-635, -213), W(2547, -1252), W(4740, -244)]
# pull it in wherever a city building still sticks out (sampled every 80 m)
c = json.load(open(os.path.join(R, "area2", "plan.json")))
city = [((e[0] - a[0]) * U[0] + (e[1] - a[1]) * U[1], (e[0] - a[0]) * V[0] + (e[1] - a[1]) * V[1]) for e in c["buildings"]]
def at(u):
    for (u0, v0), (u1, v1) in zip(edge, edge[1:]):
        if u0 <= u <= u1: return v0 + (v1 - v0) * (u - u0) / (u1 - u0)
    return edge[0][1] - 200 if u < edge[0][0] else edge[-1][1]
low = []
for i in range(int((4713 + 756) / 80) + 1):
    u = min(4713, -756 + i * 80)
    near_v = [v for x, v in city if abs(x - u) <= 90 and v > 200]
    low.append((u, min([at(u)] + near_v) - 30))
P["fence"] = top + [W(u, v) for u, v in reversed(low)]
# the entrance runs through the fence to the city's first street
gate = W(2150, 1720)
near = min((p for r in c["roads"] for p in r[1]), key=lambda p: math.dist(p, gate))
roads += [[20, [gate, [near[0], near[1]]], 0]]

P.update(buildings=blocks, kit=kits, planes=planes, extra_planes=[], paved=paved, lawns=[], roads=roads,
         cars=cars, models=[], lots=[], spawn=W(2150, 790))
json.dump(P, open(path, "w"), separators=(",", ":"))

mp = os.path.join(R, "area1", "mask.png.bin")
m = Image.open(mp).convert("L"); d = ImageDraw.Draw(m)
t = lambda l: [tuple(tx(p)) for p in l]
for q in paved: d.polygon(t(q), fill=255)
for r in roads: d.line(t(r[1]), fill=255, width=3)
m.save(mp, "PNG")
print("buildings", len(blocks), "kit", len(kits), "planes", len(planes), "city entry gap", round(math.dist(gate, near)))
