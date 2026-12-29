#!/usr/bin/env python3
"""Road ends and gaps (run last, after area1_roads.py; runs once).
City flyover gets a ramp down to the boulevard, open road ends get turning roundabouts, the loose apron lane
is joined to the taxiway and the home estate moves clear of the highway."""
import gzip, json, math, os
import numpy as np
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
g = {"__file__": os.path.join(HERE, "area1_bake.py")}
exec(open(g["__file__"]).read().split("POLY = [")[0], g)
R, tx = g["R"], g["tx"]
TW, TH, PXM, X0, Z0, SC = [g[k] for k in ("TW", "TH", "PXM", "X0", "Z0", "MAP_SCALE")]
pa, pc = os.path.join(R, "area1", "plan.json"), os.path.join(R, "area2", "plan.json")
A, C = json.load(open(pa)), json.load(open(pc))
if "turnarounds" in A:
    raise SystemExit("road ends already applied")
hp = os.path.join(R, "height_d16.bin")
q = np.frombuffer(gzip.decompress(open(hp, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64).cumsum(0).cumsum(1)
H = q * 0.1 * SC
r1 = lambda p: [round(float(c), 1) for c in p]
def closest(p, lines):
    best = (1e18, None, None)
    for l in lines:
        for a, b in zip(l, l[1:]):
            d = (b[0] - a[0], b[1] - a[1])
            n = d[0] ** 2 + d[1] ** 2
            k = max(0, min(1, ((p[0] - a[0]) * d[0] + (p[1] - a[1]) * d[1]) / n)) if n else 0
            f = (a[0] + d[0] * k, a[1] + d[1] * k)
            if math.dist(p, f) < best[0]:
                best = (math.dist(p, f), f, (d[0] / math.sqrt(n or 1), d[1] / math.sqrt(n or 1)))
    return best

# 1. flyover: the two main decks stopped 10 m up in the air
decks = [d[1] for d in C["decks"]]
def blend(pts, level, n=12):
    for i in range(1, n + 1):
        k = 1 - (i - 1) / n
        pts[-i][2] = round(pts[-i][2] * (1 - k) + level * k, 2)
level = decks[0][-1][2]
blend(decks[1], level, 24)
blend(decks[2], level)                       # this one merges into deck 0: no step
blvd = [max((r for r in C["roads"] if r[0] >= 23), key=lambda r: len(r[1]))[1]]
p0, p_ = decks[0][-1][:2], decks[0][-2][:2]
h = np.subtract(p0, p_) / math.dist(p0, p_)
_, E, T = closest(np.add(p0, h * 400), blvd)
if np.dot(T, h) < 0:
    T = (-T[0], -T[1])
B = [np.array(p0), np.add(p0, h * 140), np.subtract(E, np.multiply(T, 140)), np.array(E)]
for i in range(1, 29):
    t = i / 28
    p = (1 - t) ** 3 * B[0] + 3 * (1 - t) ** 2 * t * B[1] + 3 * (1 - t) * t * t * B[2] + t ** 3 * B[3]
    decks[0].append(r1(p) + [round(level + (0.1 - level) * t * t * (3 - 2 * t), 2)])
hit = [b for b in C["buildings"] if closest(b[:2], [[q_[:2] for q_ in decks[0][-29:]]])[0] < 11 + min(b[2], b[3]) / 2]
print("buildings under the ramp:", len(hit))

# 2. turning roundabouts [x, z, radius, height]
rounds = []
for piece, i, j in ((0, 0, 1), (1, -1, -2)):          # the two open ends of the highway
    pts = A["motorway"][piece][1]
    e, b = pts[i], pts[j]
    d = np.subtract(e[:2], b[:2]) / math.dist(e[:2], b[:2])
    rounds.append(r1(np.add(e[:2], d * 27)) + [30.0, e[2]])
gate = A["gates"][0]
rounds.append(r1(gate[0]) + [30.0, A["y"]])            # airport entrance: the two roads met at a bent, gapped joint
for i, end, rad in ((7, -1, 14.0), (8, -1, 18.0), (6, 0, 18.0)):   # loose ends of the service roads
    rounds.append(r1(A["roads"][i][1][end]) + [rad, A["y"]])
# the entrance street stops at the ring, so its sidewalks do not run over the roundabout
for road in C["roads"]:
    if math.dist(road[1][0], gate[0]) < 1.0:
        d = np.subtract(road[1][-1], road[1][0])
        cut = r1(np.add(road[1][0], d / np.linalg.norm(d) * 31.0))
        C["open_ends"] = [cut if math.dist(o, gate[0]) < 1.0 else o for o in C["open_ends"]]
        road[1][0] = cut
A["turnarounds"] = rounds
C["clear"] = [[t[0], t[1], t[2] + 3] for t in rounds]

# 3. the north-east lane that stopped in the grass
end = A["curves"][4][-1]
_, foot, _ = closest(end, [t[1] for t in A["taxi"]])
A["curve_links"].append([r1(end), r1(foot)])

# 4. home estate: 45 m away from the highway that cut its corner
M = A["home"]
a = math.radians(M["du"])
shift = (math.sin(a) * 45, -math.cos(a) * 45)
move = lambda p, k=1.0: r1((p[0] + shift[0] * k, p[1] + shift[1] * k))
M["c"] = move(M["c"])
L = M["link"]
n = max(2, len(L) // 2)
M["link"] = [move(p, max(0.0, 1 - i / n)) for i, p in enumerate(L)]
M["exit"][0] = move(M["exit"][0])
M["exit"][1] = r1(closest(M["exit"][0], [[p[:2] for p in A["motorway"][0][1]]])[1])
json.dump(A, open(pa, "w"), separators=(",", ":"))
json.dump(C, open(pc, "w"), separators=(",", ":"))

# vegetation mask + level ground under the new round places
mp = os.path.join(R, "area1", "mask.png.bin")
m = Image.open(mp).convert("L")
dr = ImageDraw.Draw(m)
for x, z, r, y in rounds:
    (u0, v0), (u1, v1) = tx((x - r - 6, z - r - 6)), tx((x + r + 6, z + r + 6))
    dr.ellipse([u0, v0, u1, v1], fill=255)
dr.line([tuple(tx(p)) for p in A["curve_links"][-1]], fill=255, width=4)
m.save(mp, "PNG")
target = H.copy()
for x, z, r, y in rounds:
    reach = r + 100.0
    i0, i1 = int((x - reach - X0) / PXM), int((x + reach - X0) / PXM) + 2
    j0, j1 = int((z - reach - Z0) / PXM), int((z + reach - Z0) / PXM) + 2
    dist = np.hypot(X0 + np.arange(i0, i1)[None, :] * PXM - x, Z0 + np.arange(j0, j1)[:, None] * PXM - z) - (r + 9)
    dist = np.maximum(dist, 0)
    nat = target[j0:j1, i0:i1]
    new = np.clip(nat, y - 0.25 - dist * 0.35, y - 0.25 + dist * 0.35)
    target[j0:j1, i0:i1] = np.where((nat < 0.5) & (dist > 3), nat, new)
changed = np.abs(target - H) > 0.05
q2 = np.where(changed, np.rint(target / SC * 10).astype(np.int64), q)
dd = np.diff(np.diff(q2, axis=0, prepend=0), axis=1, prepend=0)
assert np.abs(dd).max() < 32767
open(hp, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
print("rounds", rounds, "graded", int(changed.sum()))
