#!/usr/bin/env python3
"""Area 3 (the container port). Traced in pixels of the reference crop (PDF page 5, right side).
Run AFTER area1_bake.py and area2_bake.py. Writes world/maps/rival/area3/plan.json (read by the same
CityDistrict.gd as area 2), adds to area1/mask.png.bin and edits the terrain once (area3/terrain.stamp)."""
import gzip, json, math, os
import cv2
import numpy as np
from PIL import Image

R = os.path.join(os.path.dirname(__file__), "..", "world", "maps", "rival")
TW, TH = 3072, 2880
MAP_SCALE = 0.8
PXM = 34000.0 * MAP_SCALE / TW
X0, Z0 = -17000 * MAP_SCALE + PXM / 2, -16000 * MAP_SCALE + PXM / 2
A = np.array([[0.1648196, -0.0001588, 897.0587], [0.0001588, 0.1648196, 332.2330]])
A2 = np.array([[0.2497318, 0.0000314, 672.2915], [-0.0000314, 0.2497318, 235.5037]])   # area 2 crop, for the highway joint
W = np.array([[2.7433715, 0.0017263, -3.9293983], [0.0011944, 2.7152836, 1.7991016]])
RAW_G = 18.0
GY = RAW_G * MAP_SCALE
rng = np.random.default_rng(33)

def tx(p, M=A):
    f = M @ [p[0], p[1], 1]
    return W @ [f[0], f[1], 1]
def wp(p, M=A):
    t = tx(p, M)
    return np.array([X0 + t[0] * PXM, Z0 + t[1] * PXM])
def r1(v): return [round(float(v[0]), 1), round(float(v[1]), 1)]
def wl(l): return [r1(wp(p)) for p in l]
S = float(np.linalg.norm(wp((600, 500)) - wp((500, 500)))) / 100.0

# ---- local frame: u along the long side of the port, v across it
O = np.array([135.0, 682.0]); U = np.array([451.0, -556.0]) / math.hypot(451, 556); V = np.array([-U[1], U[0]])
ANG = math.degrees(math.atan2(U[1], U[0]))
def uv(u, v): q = O + U * u + V * v; return (float(q[0]), float(q[1]))
def box(u0, u1, v0, v1): return [uv(u0, v0), uv(u1, v0), uv(u1, v1), uv(u0, v1)]
LAND = [uv(*p) for p in [(0, 0), (716, 0), (716, 90), (775, 100), (775, 370), (716, 385), (716, 473), (0, 473), (0, 290), (-45, 270), (-45, 45), (0, 30)]]
BASINS = [box(92, 248, 226, 282), box(312, 374, 208, 280)]

lm = np.zeros((1080, 1080), np.uint8)
cv2.fillPoly(lm, [np.array(LAND, np.int32)], 255)
for b in BASINS: cv2.fillPoly(lm, [np.array(b, np.int32)], 0)
# the end of the airport runway stays as area 1 built it
a1 = json.load(open(os.path.join(R, "area1", "plan.json")))
air = []
for x, z in a1["poly"]:
    t = np.array([(x - X0) / PXM, (z - Z0) / PXM])
    f = np.linalg.solve(W[:, :2], t - W[:, 2])
    air.append(np.linalg.solve(A[:, :2], f - A[:, 2]))
airm = np.zeros((1080, 1080), np.uint8)
cv2.fillPoly(airm, [np.array(air, np.int32)], 255)

# ---- streets
def clip_line(a, b):
    out, cur = [], []
    for t in np.linspace(0, 1, 400):
        q = np.array(a) * (1 - t) + np.array(b) * t
        x, y = int(q[0]), int(q[1])
        if 0 <= x < 1080 and 0 <= y < 1080 and lm[y, x] and not airm[y, x]:
            cur.append(q)
        else:
            if len(cur) > 12: out.append([cur[0], cur[-1]])
            cur = []
    if len(cur) > 12: out.append([cur[0], cur[-1]])
    return out
lines = [(16, uv(14, 290), uv(700, 290), 1), (14, uv(14, 205), uv(300, 205), 1), (16, uv(392, 20), uv(392, 462), 1),
         (14, uv(10, 462), uv(706, 462), 1), (10, uv(14, 10), uv(385, 10), 0), (12, uv(560, 100), uv(560, 462), 0)]
roads = []
for w, a, b, big in lines:
    for seg in clip_line(a, b): roads.append([w, seg, big])

# ---- what is built where
taken = np.zeros((1080, 1080), np.uint8)
for w, seg, big in roads:
    cv2.line(taken, tuple(map(int, seg[0])), tuple(map(int, seg[1])), 255, max(1, int(w / S) + 3))
def free(pts):
    m = np.zeros((1080, 1080), np.uint8)
    cv2.fillPoly(m, [np.array(pts, np.int32)], 255)
    on = m > 0
    return lm[on].min() > 0 and not (taken[on] | airm[on]).any()
def take(pts): cv2.fillPoly(taken, [np.array(pts, np.int32)], 255)

# highway corridor: nothing built under it
HW = [[(300, 366), (420, 442), (500, 488), (548, 508)], [(300, 340), (420, 420), (505, 468), (552, 488)]]
JOINT = [(975, 618), (1040, 596)]                  # where area 2's two carriageways arrive
decks_px = [[wp(JOINT[i], A2)] + [wp(p) for p in HW[i]] for i in range(2)]
for l in HW: cv2.polylines(taken, [np.array([(150, 300 + 20 * HW.index(l))] + l, np.int32)], False, 255, int(26 / S) + 3)

# container yard: coloured stacks in long rows with gantry cranes over them
stacks, gantries = [], []
slots, v = [], 24.0
while v < 186:
    depth, u = float(rng.uniform(22, 36)), float(rng.uniform(16, 34))
    while u < 372:
        length = float(rng.uniform(22, 56))
        slots.append((u, v + float(rng.uniform(-2, 2)), length, depth))
        u += length + float(rng.uniform(5, 15))
    v += depth + float(rng.uniform(6, 12))
for u, v, length, depth in slots:
        if rng.random() < 0.03 or not free(box(u, u + length, v, v + depth)): continue     # some bays stand empty
        take(box(u, u + length, v, v + depth))
        tilt = float(rng.uniform(-2.5, 2.5))
        tall = int(rng.integers(2, 6))
        col = int(rng.choice([0, 0, 0, 0, 1, 2, 3]))
        for vv in np.arange(v + 2.0, v + depth - 1, 3.0):
            for uu in np.arange(u + 2.0, u + length - 1, 3.3):
                if rng.random() < 0.94:
                    c = col if rng.random() < 0.8 else int(rng.integers(5))
                    stacks.append(r1(wp(uv(uu, vv))) + [ANG + tilt, int(rng.integers(1, tall)), c])
        if rng.random() < 0.55:
            gantries.append(r1(wp(uv(u + length * float(rng.uniform(.2, .8)), v + depth / 2))) + [ANG + 90 + tilt, round((depth + 3) * S, 1)])
# stacks on the two aprons that stick out at the ends
for u0, u1, v0, v1 in ((728, 768, 105, 360), (-40, -6, 55, 262)):
    for u in np.arange(u0, u1, 4.4):
        for v in np.arange(v0, v1, 5.0):
            if rng.random() < 0.8:
                stacks.append(r1(wp(uv(u, v))) + [ANG + 90, int(rng.integers(1, 4)), int(rng.integers(5))])

buildings, placed = [], []
def add(u, v, lu, lv, h, kind, roof):
    pts = box(u - lu / 2, u + lu / 2, v - lv / 2, v + lv / 2)
    if not free(pts): return False
    take(box(u - lu / 2 - 2, u + lu / 2 + 2, v - lv / 2 - 2, v + lv / 2 + 2))
    placed.append(box(u - lu / 2 - 2, u + lu / 2 + 2, v - lv / 2 - 2, v + lv / 2 + 2))
    buildings.append(r1(wp(uv(u, v))) + [round(lu * S, 1), round(lv * S, 1), h, kind, roof, round(ANG, 1)])
    return True
# the landmark halls of the reference, then the rest of each block
for u, v, lu, lv, h, k, rf in ((440, 250, 60, 26, 20, "shed", "w"), (500, 240, 44, 44, 16, "flat", "w"), (520, 330, 56, 30, 24, "office", "w"),
                               (600, 250, 46, 54, 18, "shed", "w"), (600, 330, 30, 60, 14, "shed", "g"), (668, 230, 40, 70, 16, "shed", "g"),
                               (430, 330, 34, 40, 30, "office", "g"), (440, 420, 60, 30, 18, "shed", "w"), (670, 420, 50, 40, 22, "office", "w")):
    add(u, v, lu, lv, h, k, rf)
# the rest of each block: irregular lanes, warehouses of every size, yards in between
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import organic
from shapely.geometry import Polygon, LineString
from shapely.ops import unary_union
land_geo = Polygon(LAND).difference(unary_union([Polygon(b) for b in BASINS]))
no_go = unary_union([Polygon(air).buffer(2), Polygon(box(10, 385, 10, 200))] +
                    [LineString([(150, 300 + 20 * i)] + l).buffer(13 / S + 4) for i, l in enumerate(HW)])
landmarks = unary_union([Polygon(box_) for box_ in placed]) if placed else Polygon()
area = land_geo.buffer(-3).difference(no_go).difference(landmarks)
streets, lots = organic.generate(rng, land_geo, area, area, [uv(150, 330), uv(230, 430), uv(330, 340), uv(470, 130), uv(520, 390), uv(640, 300), uv(620, 110)],
                                 [ANG - 6, ANG + 11, ANG + 2, ANG - 15, ANG + 7, ANG - 3, ANG + 19], block=(42, 88), lot=(10.0, 30.0), amp=2.4,
                                 street_w=2.4, fixed=[([tuple(seg[0]), tuple(seg[1])], w / S) for w, seg, big in roads], empty=0.12)
roads += [[11.0 if big else 8.0, [np.array(q) for q in pts], 0] for big, pts in streets]
yards = []
for c, lu, lv, th, empty in lots:
    deg = round(math.degrees(th), 1)
    if empty:
        yards.append(r1(wp(c)) + [round(lu * S, 1), round(lv * S, 1), deg, ["parking", "parking", "site", "garden"][int(rng.integers(4))]])
    else:
        kind = ["shed", "shed", "shed", "shed", "office", "flat", "brick"][int(rng.integers(7))]
        buildings.append(r1(wp(c)) + [round(lu * S, 1), round(lv * S, 1), int(rng.integers(7, 19)), kind, "wggd"[int(rng.integers(4))], deg,
                                      ["box", "box", "box", "L", "U"][int(rng.integers(5))], int(rng.integers(1000))])

# ---- quay cranes, ships, tanks, lamps, lorries
cranes = []
def crane(u, v, du, dv): cranes.append(r1(wp(uv(u, v))) + [round(math.degrees(math.atan2(*(U * du + V * dv)[::-1])), 1)])
for u in (60, 140, 220, 300): crane(u, 12 if u > 0 else 0, 0, -1)
for u in (120, 190): crane(u, 217, 0, 1)
for v in (90, 150, 210): crane(-30, v, -1, 0)
for v in (140, 220, 300): crane(752, v, 1, 0)
for u in (500, 620): crane(u, 458, 0, 1)
ships = [r1(wp(uv(u, v))) + [round(ANG + a, 1), s] for u, v, a, s in ((150, -28, 0, 150), (330, -28, 0, 120), (805, 210, 90, 140), (-80, 150, 90, 130), (170, 255, 0, 85), (560, 505, 0, 160))]
tanks = [r1(wp(uv(u, v))) + [round(ANG, 1)] for u, v in ((690, 340), (690, 130))]
lamps, parked = [], []
for w, seg, big in roads:
    a, b = wp(seg[0]), wp(seg[-1]); L = float(np.linalg.norm(b - a))
    if L < 1: continue
    d = (b - a) / L; n = np.array([-d[1], d[0]])
    if len(seg) > 2: continue        # lamps and lorries stand on the straight main roads only
    for side in (-1, 1):
        for s in np.arange(12 if side > 0 else 34, L - 8, 45.0):
            lamps.append(r1(a + d * s + n * side * (w * .5 + 1.5)) + [round(math.atan2(-n[1] * side, -n[0] * side), 3)])
        for s in np.arange(15, L - 15, 16.0):
            if rng.random() < 0.12:
                parked.append(r1(a + d * s + n * side * (w * .5 - 1.3)) + [round(math.atan2(-n[1] * side, -n[0] * side) + math.pi / 2, 3)])
trees = []
for u0, u1, v0, v1 in ((8, 70, 420, 452), (660, 706, 440, 456), (398, 440, 160, 190)):
    for u in np.arange(u0, u1, 3.5):
        for v in np.arange(v0, v1, 3.5):
            q = uv(u + rng.uniform(-1, 1), v + rng.uniform(-1, 1))
            if lm[int(q[1]), int(q[0])] and not airm[int(q[1]), int(q[0])] and not taken[int(q[1]), int(q[0])]: trees.append(r1(wp(q)))

decks = []
for n, pts in enumerate(decks_px):
    dense = [pts[0]]
    for a, b in zip(pts, pts[1:]):
        k = max(1, int(np.linalg.norm(b - a) / 14.0))
        dense += [a + (b - a) * (i + 1) / k for i in range(k)]
    dist = [0.0]
    for a, b in zip(dense, dense[1:]): dist.append(dist[-1] + float(np.linalg.norm(b - a)))
    h = 10.0 + 0.06 * n
    decks.append([24, [r1(p) + [round(0.15 + (h - 0.15) * min(1.0, (dist[-1] - s) / 190.0), 2)] for p, s in zip(dense, dist)]])

from shapely.geometry import Polygon as _P
_cut = _P(LAND).difference(_P(air).buffer(0.8))
a2px = json.load(open(os.path.join(R, "area2", "plan.json")))
for l2 in a2px["lands"]:
    _cut = _cut.difference(_P([np.linalg.solve(A[:, :2], np.linalg.solve(W[:, :2], np.array([(x - X0) / PXM, (z - Z0) / PXM]) - W[:, 2]) - A[:, 2]) for x, z in l2]))
LANDS = [wl(list(p.exterior.coords)[:-1]) for p in organic.polys_of(_cut) if p.area > 50]
plan = {"y": GY, "s": S, "lands": LANDS, "holes": [wl(b) for b in BASINS], "parks": [], "piers": [], "yards": [wl(box(14, 385, 14, 196))], "lots": yards,
        "roads": [[w, wl(seg), big] for w, seg, big in roads], "taxi": [], "runways": [], "buildings": buildings, "decks": decks,
        "crossings": [], "signals": [], "trees": trees, "av_trees": [], "palms": [], "lamps": lamps, "parked": parked,
        "containers": [], "stacks": stacks, "gantries": gantries, "ships": ships, "cranes": cranes, "tanks": tanks, "special": [],
        "spawn": r1(wp(uv(300, 290)))}
os.makedirs(os.path.join(R, "area3"), exist_ok=True)
json.dump(plan, open(os.path.join(R, "area3", "plan.json"), "w"), separators=(",", ":"))

def texp(l): return np.array([tx(p) for p in l])
def fill(img, pts, val): cv2.fillPoly(img, [np.round(pts).astype(np.int32)], val)
mp = os.path.join(R, "area1", "mask.png.bin")
mask = np.array(Image.open(mp).convert("L"))
fill(mask, texp(LAND), 255)
Image.fromarray(mask).save(mp, "PNG")
pp = os.path.join(R, "area1", "pave.png.bin")
pave = np.array(Image.open(pp).convert("L"))
for l in LANDS: cv2.fillPoly(pave, [np.round(np.array([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in l])).astype(np.int32)], 255)
Image.fromarray(pave).save(pp, "PNG")

stamp = os.path.join(R, "area3", "terrain.stamp")
if not os.path.exists(stamp):
    path = os.path.join(R, "height_d16.bin")
    q = np.frombuffer(gzip.decompress(open(path, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64).cumsum(0).cumsum(1)
    keep = np.zeros((TH, TW), np.uint8)          # ground that areas 1 and 2 already own
    fill(keep, np.array([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in a1["poly"]]), 255)
    a2 = json.load(open(os.path.join(R, "area2", "plan.json")))
    for poly in a2["lands"]:
        fill(keep, np.array([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in poly]), 255)
    land = np.zeros((TH, TW), np.uint8); fill(land, texp(LAND), 255)
    water = np.zeros((TH, TW), np.uint8)
    fill(water, texp(box(-70, 800, -40, 500)), 255)
    water = (water > 0) & (land == 0) & (keep == 0)
    for b in BASINS:
        bm = np.zeros((TH, TW), np.uint8); fill(bm, texp(b), 255); water |= (bm > 0); land[bm > 0] = 0
    q[land > 0] = int(RAW_G * 10)
    q[water] = -60
    dd = np.diff(np.diff(q, axis=0, prepend=0), axis=1, prepend=0)
    assert np.abs(dd).max() < 32767
    open(path, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
    sp = os.path.join(R, "splat.png.bin")
    im = np.array(Image.open(sp).convert("RGB"))
    m = np.zeros(im.shape[:2], np.uint8); fill(m, texp(LAND) * [im.shape[1] / TW, im.shape[0] / TH], 255)
    im[m > 0] = (0, 0, 0)
    Image.fromarray(im).save(sp, "PNG")
    open(stamp, "w").write("area 3\n")
    print("terrain edited: land", int((land > 0).sum()), "water", int(water.sum()))
print("roads", len(roads), "buildings", len(buildings), "stacks", len(stacks), "gantries", len(gantries), "cranes", len(cranes), "S", round(S, 2))
