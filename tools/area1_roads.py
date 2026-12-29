#!/usr/bin/env python3
"""Road fixes for area 1 (run last: after area1_bake.py, area1_models.py, area1_layout.py).
West highway rerouted between the city and the airport with a height profile (max 7 %) and bridges,
north-east apron lanes linked to each other and to the taxiway, fence kept off the roads.
Writes plan.json, mask.png.bin and (once, see roads.stamp) grades height_d16.bin."""
import gzip, json, math, os
import numpy as np
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
g = {"__file__": os.path.join(HERE, "area1_bake.py")}
exec(open(g["__file__"]).read().split("POLY = [")[0], g)
R, tx = g["R"], g["tx"]
TW, TH, PXM, X0, Z0, SC, Y = g["TW"], g["TH"], g["PXM"], g["X0"], g["Z0"], g["MAP_SCALE"], g["GY"]
path = os.path.join(R, "area1", "plan.json")
P = json.load(open(path))
if "motorway" in P:
    raise SystemExit("roads already applied")
a, b = P["runways"][0][0], P["runways"][0][1]
L = math.dist(a, b)
U = ((b[0] - a[0]) / L, (b[1] - a[1]) / L)
V = (-U[1], U[0])
def W(u, v): return (a[0] + U[0] * u + V[0] * v, a[1] + U[1] * u + V[1] * v)
def UV(p): return ((p[0] - a[0]) * U[0] + (p[1] - a[1]) * U[1], (p[0] - a[0]) * V[0] + (p[1] - a[1]) * V[1])

hp = os.path.join(R, "height_d16.bin")
q = np.frombuffer(gzip.decompress(open(hp, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64).cumsum(0).cumsum(1)
H = q * 0.1 * SC
def height(p):
    u, v = (p[0] - X0) / PXM, (p[1] - Z0) / PXM
    i, j = int(u), int(v)
    fu, fv = u - i, v - j
    return (H[j, i] * (1 - fu) + H[j, i + 1] * fu) * (1 - fv) + (H[j + 1, i] * (1 - fu) + H[j + 1, i + 1] * fu) * fv

def smooth(pts, n=16):
    p = [pts[0]] + pts + [pts[-1]]
    out = []
    for i in range(1, len(p) - 2):
        for k in range(n):
            t = k / n
            out.append(tuple(0.5 * (2 * p[i][j] + (p[i+1][j] - p[i-1][j]) * t + (2*p[i-1][j] - 5*p[i][j] + 4*p[i+1][j] - p[i+2][j]) * t*t
                             + (3*p[i][j] - p[i-1][j] - 3*p[i+1][j] + p[i+2][j]) * t**3) for j in (0, 1)))
    return out + [pts[-1]]

def resample(pts, step):
    s = [0.0]
    for p0, p1 in zip(pts, pts[1:]):
        s.append(s[-1] + math.dist(p0, p1))
    n = int(s[-1] / step) + 1
    t = np.linspace(0, s[-1], n + 1)
    return np.stack([np.interp(t, s, [p[0] for p in pts]), np.interp(t, s, [p[1] for p in pts])], 1), t

# ───── 1-3: the highway = north piece + the wide city boulevard (already there) + south-east piece ─────
WIDTH = 24.0
BLVD_P = os.path.join(R, "area2", "plan.json")
C = json.load(open(BLVD_P))
blvd = [tuple(p) for p in max((r for r in C["roads"] if r[0] >= 23), key=lambda r: len(r[1]))[1]]
old = P["highway2"][0][1]                       # the northern stretch is kept (it never touched the city)
north = [tuple(p) for p in old if p[1] < -6700]

def piece(route, start=None, end=None):
    """route -> (points, distance, heights, bridge flags); start/end pin the height where it meets a city street."""
    pts, s = resample(smooth(route), 8.0)
    ground = np.array([height(p) for p in pts])
    y = np.where(ground < 4.0, 11.0, ground)
    y = np.convolve(np.pad(y, 8, mode="edge"), np.ones(17) / 17, mode="valid")
    for end_, val in ((0, start), (-1, end)):
        if val is not None:
            dist = np.abs(s - s[end_])
            y = np.where(dist < 24.0, val, y)
    d = np.abs(s[:, None] - s[None, :]) * 0.065
    y = 0.5 * ((y[None, :] + d).min(1) + (y[None, :] - d).max(1))
    bridge = (ground < 3.0) | (y - ground > 5.0)
    return pts, s, y, bridge

pieces = [piece(north[::6] + [(4864.0, -6610.0), (4975.0, -6370.0), (5110.0, -6190.0), (5213.0, -6020.0), blvd[0]], end=Y),
          piece([blvd[-1], (9530.0, -3165.0), (9710.0, -2975.0), (9820.0, -2810.0), (9901.1, -2699.0)], start=Y)]
P["motorway"] = [[WIDTH, [[round(float(p[0]), 1), round(float(p[1]), 1), round(float(h), 2), int(f)]
                          for p, h, f in zip(pts, y, bridge)]] for pts, s, y, bridge in pieces]
del P["highway2"]

# home estate: a short street from its grid to the highway
u0, v0 = UV(P["home"]["c"])
street_u = u0 + P["home"]["u"] * 0.5
from_ = W(street_u, v0 + P["home"]["v"] * 0.5)
foot = min(pieces[0][0], key=lambda p: math.dist(p, from_))
P["home"]["exit"] = [[round(c, 1) for c in from_], [round(float(c), 1) for c in foot]]

# ───── city side: the boulevard had no junction with any street, and its sidewalk blocked the airport gate ─────
CONNECT = [[[5202.7, -5445.4], [5235.2, -5445.9]], [[5548.3, -5085.6], [5556.0, -5102.1]], [[6193.6, -4778.7], [6203.8, -4800.6]], [[6625.5, -4534.9], [6657.3, -4588.7]], [[7026.7, -4318.6], [7049.4, -4356.9]], [[7991.3, -3756.3], [8003.1, -3777.4]], [[8416.9, -3488.0], [8441.7, -3532.3]]]   # dead-end city street -> boulevard
gate = P["roads"][-1][1]
P["gates"] = [[gate[0], gate[1], 20.0]]         # the fence stays open there; CityStreets draws the road
P["roads"] = P["roads"][:-1]
for p0, p1 in CONNECT:
    d = math.dist(p0, p1)
    over = [round(p1[i] + (p1[i] - p0[i]) / d * 2.0, 1) for i in (0, 1)]
    C["roads"].append([11.0, [p0, over], 0])
C["roads"].append([20.0, [gate[0], gate[1]], 0])
C["open_ends"] = [list(blvd[0]), list(blvd[-1]), gate[0]]
json.dump(C, open(BLVD_P, "w"), separators=(",", ":"))

# ───── 5: fence on the airport side of the boulevard and the highway ─────
line = [tuple(p) for p in pieces[0][0]] + [tuple(p) for p in resample(blvd, 8.0)[0]]
road_uv = [UV(p) for p in line]
def road_v(u):
    c = [v for x, v in road_uv if abs(x - u) < 45 and v > 500]
    return min(c) if c else None
top = P["fence"][:3]
old_uv = [UV(p) for p in P["fence"][3:]]
low = []
for u in range(4600, -701, -100):
    v = road_v(u)
    ov = min(old_uv, key=lambda o: abs(o[0] - u))[1]
    low.append((u, ov if v is None else min(ov, v - 34)))
# ───── 4: north-east lanes ─────
curves = [[tuple(p) for p in c] for c in P["curves"]]
def closest(a_, b_):
    return min(((math.dist(p, r), p, r) for p in a_ for r in b_), key=lambda t: t[0])
def dense(l): return [tuple(p) for p in resample(l, 6.0)[0]]
links = []
for i, j in ((0, 1), (0, 3)):
    _, p, r = closest(dense(curves[i]), dense(curves[j]))
    links.append([p, r])
taxis = [t[1] for t in P["taxi"]]
for i in (1, 3):                                # two ways onto the parallel taxiway
    best = None
    for t in taxis:
        c = closest(dense(curves[i]), dense(t))
        if best is None or c[0] < best[0]:
            best = c
    links.append([best[1], best[2]])
P["curve_links"] = [[[round(float(c), 1) for c in p] for p in l] for l in links]

# fence north side: push it out past every lane
lane_uv = [UV(p) for c in curves for p in dense(c)]
top_uv = [UV(p) for p in top]
out_top = [top_uv[0]]
for x in range(int(top_uv[0][0]) + 250, int(top_uv[2][0]), 250):
    seg = 0 if x <= top_uv[1][0] else 1
    (x0, y0), (x1, y1) = top_uv[seg], top_uv[seg + 1]
    line_v = y0 + (y1 - y0) * (x - x0) / (x1 - x0)
    near = [v for u, v in lane_uv if abs(u - x) < 180]
    out_top.append((x, min([line_v] + [v - 45 for v in near])))
out_top.append(top_uv[2])
P["fence"] = [[round(c, 1) for c in W(*p)] for p in out_top + low]
json.dump(P, open(path, "w"), separators=(",", ":"))

# ───── vegetation mask ─────
mp = os.path.join(R, "area1", "mask.png.bin")
m = Image.open(mp).convert("L")
dr = ImageDraw.Draw(m)
t = lambda l: [tuple(tx(p)) for p in l]
for pc in pieces:
    dr.line(t(pc[0]), fill=255, width=6, joint="curve")
for c in curves + links:
    dr.line(t(dense(c)), fill=255, width=4)
dr.line(t(P["home"]["exit"]), fill=255, width=3)
m.save(mp, "PNG")

# ───── grade the ground under roads that are not bridges ─────
stamp = os.path.join(R, "area1", "roads.stamp")
if not os.path.exists(stamp):
    target = H.copy()
    best = np.full(H.shape, 1e9)                # distance to the nearest road edge
    def grade(p, level, half, slope=0.35):
        global best
        reach = half + 130.0
        i0, i1 = int((p[0] - reach - X0) / PXM), int((p[0] + reach - X0) / PXM) + 2
        j0, j1 = int((p[1] - reach - Z0) / PXM), int((p[1] + reach - Z0) / PXM) + 2
        xx = X0 + np.arange(i0, i1) * PXM
        zz = Z0 + np.arange(j0, j1) * PXM
        dist = np.maximum(np.hypot(xx[None, :] - p[0], zz[:, None] - p[1]) - half, 0.0)
        sub = best[j0:j1, i0:i1]
        closer = dist < sub
        sub[closer] = dist[closer]
        nat = H[j0:j1, i0:i1]
        new = np.clip(nat, level - dist * slope, level + dist * slope)
        new = np.where((nat < 0.5) & (dist > 3.0), nat, new)     # the sea stays sea
        target[j0:j1, i0:i1][closer] = new[closer]
    for pts, s, y, bridge in pieces:
        for p, h, f in zip(pts, y, bridge):
            if not f:
                grade(p, h - 0.25, WIDTH * 0.5 + 11.0)
    for c in curves + links:
        for p in dense(c):
            grade(p, Y - 0.05, 12.0 + 11.0)
    changed = np.abs(target - H) > 0.05
    q2 = np.where(changed, np.rint(target / SC * 10).astype(np.int64), q)
    dd = np.diff(np.diff(q2, axis=0, prepend=0), axis=1, prepend=0)
    assert np.abs(dd).max() < 32767
    open(hp, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
    open(stamp, "w").write("ground graded under the area 1 roads\n")
    print("graded texels", int(changed.sum()))

for pts, s, y, bridge in pieces:
    print("highway piece", int(s[-1]), "m, max grade %.1f%%" % (np.abs(np.diff(y) / np.diff(s)).max() * 100), "bridge m", int(bridge.sum() * 8))
print("curve links", [int(math.dist(*l)) for l in links], "gate", gate)
