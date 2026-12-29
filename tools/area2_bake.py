#!/usr/bin/env python3
"""Area 2 (the city under the airport). Traced in pixels of the reference crop (PDF page 4, right side).
Run AFTER tools/area1_bake.py: writes world/maps/rival/area2/plan.json, adds to area1/mask.png.bin,
edits the terrain once (area2/terrain.stamp) and removes area-1 items that stand under the new viaducts."""
import gzip, json, math, os
import cv2
import numpy as np
from PIL import Image, ImageFilter
import sys
from shapely.geometry import Polygon, LineString, box as sbox
from shapely.ops import unary_union
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import organic

R = os.path.join(os.path.dirname(__file__), "..", "world", "maps", "rival")
TW, TH = 3072, 2880
MAP_SCALE = 0.8
PXM = 34000.0 * MAP_SCALE / TW
X0, Z0 = -17000 * MAP_SCALE + PXM / 2, -16000 * MAP_SCALE + PXM / 2
A = np.array([[0.2497318, 0.0000314, 672.2915], [-0.0000314, 0.2497318, 235.5037]])
W = np.array([[2.7433715, 0.0017263, -3.9293983], [0.0011944, 2.7152836, 1.7991016]])
RAW_G = 18.0                   # height in the file; the game multiplies by MAP_SCALE
GY = RAW_G * MAP_SCALE
rng = np.random.default_rng(22)

def tx(p):
    f = A @ [p[0], p[1], 1]
    return W @ [f[0], f[1], 1]
def wp(p):
    t = tx(p)
    return np.array([X0 + t[0] * PXM, Z0 + t[1] * PXM])
def r1(v): return [round(float(v[0]), 1), round(float(v[1]), 1)]
def wl(l): return [r1(wp(p)) for p in l]
S = float(np.linalg.norm(wp((600, 500)) - wp((500, 500)))) / 100.0   # metres per crop pixel

LAND = [(125,268),(215,276),(300,250),(385,240),(420,296),(600,428),(800,538),(960,632),(940,665),(880,665),(800,668),(780,700),(745,720),(690,722),
        (655,745),(630,748),(540,745),(520,752),(470,750),(420,760),(365,760),(300,758),(285,742),(258,700),(232,658),(215,640),(190,578),(176,520),(162,450),(150,400),(138,330)]
REGION = [(115,255),(395,295),(965,628),(875,825),(285,825),(160,600)]   # inside this, everything that is not LAND is water
BASINS = [[(337,668),(357,668),(364,755),(341,757)], [(524,702),(574,702),(574,744),(526,746)]]
PARKS = [[(668,556),(770,560),(890,612),(860,632),(760,618),(690,610)], [(690,640),(765,636),(800,668),(775,698),(712,706),(690,682)],
         [(526,704),(545,702),(548,742),(528,744)], [(452,545),(470,545),(474,590),(456,590)], [(822,590),(905,620),(935,636),(850,640)]]
# piers and quays standing in the water (concrete decks)
PIERS = [[(580,642),(622,640),(636,812),(586,812)], [(668,765),(696,765),(698,812),(668,812)], [(745,722),(790,718),(880,742),(866,815),(748,822)],
         [(303,752),(312,752),(302,832),(293,830)], [(334,755),(344,755),(350,812),(340,812)], [(352,752),(372,752),(374,838),(362,838)],
         [(393,752),(401,752),(408,834),(399,834)], [(428,752),(437,752),(446,806),(437,806)], [(464,748),(472,748),(490,806),(481,806)],
         [(150,498),(178,500),(178,508),(150,506)], [(188,600),(215,606),(213,616),(186,610)], [(160,262),(190,256),(244,268),(242,276)]]
# ---- elevated highways: points, width (m), which ends come down to the ground (start, end), deck height (m)
DECKS = [
    ([(188,302),(215,300),(300,345),(380,412),(440,450),(520,472),(600,500),(700,542),(800,578),(890,602),(975,618)], 24, (True, False), 10.0),
    ([(245,278),(320,318),(385,385),(430,425),(510,450),(600,478),(700,515),(800,550),(890,577),(965,592),(1040,596)], 24, (False, False), 10.06),
    ([(378,100),(385,180),(373,255),(378,322),(400,378),(432,412),(478,440),(540,462)], 20, (True, False), 10.12),
    ([(245,278),(300,262),(350,245),(376,228)], 14, (False, False), 10.18),
    ([(245,278),(215,300),(216,350),(238,420),(262,495)], 18, (False, True), 10.24),
    ([(445,452),(463,498),(486,575),(503,645),(516,710),(523,745)], 20, (False, True), 9.7),
    ([(588,492),(565,540),(546,595),(530,645),(522,680)], 16, (False, True), 9.76),
    ([(500,668),(560,650),(640,630),(720,624),(800,622),(880,636),(940,652),(972,642),(950,615),(905,604)], 16, (True, False), 9.82),
]
# main avenues on the ground (crop px, width m)
AVENUES = [([(150,330),(170,420),(185,500),(205,590),(250,665),(300,742),(430,748),(560,736),(575,738)], 20),
           ([(280,350),(290,450),(305,560),(330,660),(345,665)], 22), ([(200,505),(320,490),(455,470),(560,490)], 20),
           ([(215,640),(330,620),(470,600),(590,590),(668,585)], 20), ([(575,500),(590,600),(605,660),(610,740),(612,800)], 22),
           ([(660,612),(668,660),(672,720)], 16)]
def smooth(pts, k=6):
    q = [np.array(p, float) for p in [pts[0]] + pts + [pts[-1]]]
    out = []
    for i in range(1, len(q) - 2):
        for t in np.linspace(0, 1, k, endpoint=False):
            p0, p1, p2, p3 = q[i - 1], q[i], q[i + 1], q[i + 2]
            out.append(tuple(0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3)))
    return out + [tuple(q[-2])]
AVENUES = [(smooth(p), w) for p, w in AVENUES]
PORT_YARDS = [[(260,665),(292,668),(300,745),(268,742)], [(364,668),(424,668),(430,745),(370,750)]]
# buildings from the project's own models: file, crop position, scale, half size in pixels
SPECIAL = [
    ("new/hospital-building-v2-lod0", (318,418), 1.3, 9), ("new/school-building", (262,560), 1.4, 9), ("new/fire-station-v1-lod0", (545,540), 1.2, 6),
    ("new/parking_garage", (420,525), 1.4, 9), ("new/parking_garage", (352,628), 1.3, 8), ("new/small_red_gas_station", (232,455), 1.0, 7),
    ("new/small_red_gas_station", (640,560), 1.0, 7), ("new/roadside_shop_cafe", (375,500), 0.06, 5), ("new/roadside_shop_cafe", (500,600), 0.06, 5),
    ("new/roadside_shop_cafe", (265,400), 0.06, 5), ("reused/hungry_jacks_restaurant_low_poly", (440,640), 0.8, 7),
    ("reused/indian_bike_driving_3d_police_station", (395,585), 34.0, 6),
]
ANG = -12.0                    # the street grid of this city leans with the coast

K = 4
def raster(polys, lines=(), shape=(1080, 1080)):
    m = np.zeros((shape[0] * K, shape[1] * K), np.uint8)
    for p in polys:
        cv2.fillPoly(m, [np.array(p, np.float64).__mul__(K).astype(np.int32)], 255)
    for pts, w in lines:
        cv2.polylines(m, [(np.array(pts, np.float64) * K).astype(np.int32)], False, 255, max(1, int(w * K)))
    return m
land = raster([LAND])
er = lambda m, px: cv2.erode(m, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (int(px * K) | 1,) * 2))
blocked_p = raster(PARKS + BASINS + PORT_YARDS)
deck_px = raster([], [(d[0], d[1] / S + 1.6) for d in DECKS])
ramp_lines = []
for pts, w, (a, b), h in DECKS:        # the sloping ends: nothing may stand or drive under them
    for flag, seq in ((a, pts), (b, pts[::-1])):
        if flag:
            left, run = 190.0 / S, [seq[0]]
            for p, q in zip(seq, seq[1:]):
                L = math.dist(p, q)
                if L >= left:
                    run.append((p[0] + (q[0] - p[0]) * left / L, p[1] + (q[1] - p[1]) * left / L)); break
                run.append(q); left -= L
            ramp_lines.append((run, w / S + 3))
ramps = raster([], ramp_lines)

def runs(samples, ok, min_len=12):
    out, cur = [], []
    for p in samples:
        x, y = int(p[0] * K), int(p[1] * K)
        if 0 <= x < ok.shape[1] and 0 <= y < ok.shape[0] and ok[y, x]:
            cur.append(p)
        else:
            if len(cur) > min_len: out.append([cur[0], cur[-1]])
            cur = []
    if len(cur) > min_len: out.append([cur[0], cur[-1]])
    return out

# ---- the airport owns its ground: the city starts where it ends
a1p = json.load(open(os.path.join(R, "area1", "plan.json")))
def world_to_px(x, z):
    t = np.array([(x - X0) / PXM, (z - Z0) / PXM])
    f = np.linalg.solve(W[:, :2], t - W[:, 2])
    return np.linalg.solve(A[:, :2], f - A[:, 2])
airport = Polygon([world_to_px(x, z) for x, z in a1p["poly"]])
land_geo = Polygon(LAND).difference(airport.buffer(1.0))
LANDS = [list(p.exterior.coords)[:-1] for p in organic.polys_of(land_geo) if p.area > 50]
av_geo = unary_union([LineString(p).buffer(w / S / 2 + 0.8) for p, w in AVENUES])
specials_geo = unary_union([Polygon([(x - h, y - h), (x + h, y - h), (x + h, y + h), (x - h, y + h)]) for _, (x, y), _, h in SPECIAL])
closed = unary_union([Polygon(p) for p in PARKS + BASINS + PORT_YARDS] + [LineString(pts).buffer(w / 2) for pts, w in ramp_lines])
road_area = land_geo.buffer(-4).difference(closed).difference(specials_geo)
deck_geo = unary_union([LineString(d[0]).buffer(d[1] / S / 2 + 0.8) for d in DECKS])
lot_area = land_geo.buffer(-3).difference(closed).difference(specials_geo.buffer(0.8)).difference(deck_geo).difference(av_geo)
SEEDS = [(185,350),(300,340),(235,480),(360,420),(490,530),(390,590),(250,690),(330,700),(450,690),(560,640),(650,600),(700,700),(850,645),(620,480)]
ANGLES = [-4, 27, -14, 8, -22, 3, -31, 14, -7, 21, -12, 34, 6, 24]
seed_ok = [(q, a) for q, a in zip(SEEDS, ANGLES) if land_geo.buffer(5).covers(organic.Point(q))]
g_streets, lots = organic.generate(rng, land_geo, road_area, lot_area, [q for q, a in seed_ok], [a for q, a in seed_ok],
                                   block=(24, 52), lot=(6.0, 12.5), amp=3.2, fixed=[(p, w / S) for p, w in AVENUES])
streets = [[15.0 if big else float(rng.choice([8.0, 9.5, 11.0, 12.5])), pts, 0] for big, pts in g_streets]
for pts, w in AVENUES:
    for l in organic.lines_of(LineString(pts).intersection(land_geo.buffer(-2))):
        streets.append([float(w), [np.array(q, float) for q in l.coords], 1])
road_px = raster([], [([tuple(q) for q in s[1]], s[0] / S + 1.4) for s in streets])

CORE = np.array([430.0, 545.0])
buildings, yards_extra = [], []
occ = raster([LANDS[0]]) if LANDS else land.copy()
occ &= ~blocked_p & ~deck_px & ~road_px
def rect(c, lu, lv, th, pad=0.0):
    u = np.array([math.cos(th), math.sin(th)]); v = np.array([-u[1], u[0]])
    return [c + u * i * (lu / 2 + pad) + v * j * (lv / 2 + pad) for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
for c, lu, lv, th, empty in lots:
    d = np.linalg.norm(c - CORE)
    tall = max(0.0, 1.0 - d / 230.0)
    if empty:
        kind = ["parking", "parking", "garden", "garden", "court", "site"][int(rng.integers(6))]
        yards_extra.append(r1(wp(c)) + [round(lu * S, 1), round(lv * S, 1), round(math.degrees(th), 1), kind])
    else:
        h = float(rng.integers(6, 24)) + tall * float(rng.integers(0, 42))
        if tall > 0.5 and rng.random() < 0.08: h += float(rng.integers(20, 50))
        big, small = max(lu, lv) * S, min(lu, lv) * S
        if h > 45:
            kind, shape = ("tower" if rng.random() < 0.6 else "office"), ["step", "cyl", "box", "step"][int(rng.integers(4))]
        elif big < 34 and h < 17 and rng.random() < 0.6:
            kind, shape, h = "house", "house", float(rng.integers(5, 11))
        else:
            kind = ["shop", "office", "office", "flat", "flat", "brick", "brick", "shed"][int(rng.integers(8))]
            shape = ["box", "box", "step", "L", "U", "box"][int(rng.integers(6))]
            if small > 50 and rng.random() < 0.35: shape = "court"
            if kind == "shed": h = min(h, 14.0)
        buildings.append(r1(wp(c)) + [round(lu * S, 1), round(lv * S, 1), round(h), kind, "wggdd"[int(rng.integers(5))], round(math.degrees(th), 1), shape, int(rng.integers(1000))])
    cv2.fillPoly(occ, [(np.array(rect(c, lu, lv, th, 0.7)) * K).astype(np.int32)], 0)

# ---- crossings and traffic lights where streets meet
def cross(p, q, a, b):
    r, s = q - p, b - a
    den = r[0] * s[1] - r[1] * s[0]
    if abs(den) < 1e-6: return None
    t = ((a - p)[0] * s[1] - (a - p)[1] * s[0]) / den
    w = ((a - p)[0] * r[1] - (a - p)[1] * r[0]) / den
    if -0.01 < t < 1.01 and -0.01 < w < 1.01: return p + r * t
    return None
segs = [(np.array(s[1][i], float), np.array(s[1][i + 1], float), s[0], s[2], n) for n, s in enumerate(streets) for i in range(len(s[1]) - 1)]
joints = []
for i, a in enumerate(segs):
    for b in segs[i + 1:]:
        if a[4] == b[4] or max(abs(a[0][0] - b[0][0]), abs(a[0][1] - b[0][1])) > 90: continue
        p = cross(a[0], a[1], b[0], b[1])
        if p is None or any(np.linalg.norm(p - j[0]) < 6 for j in joints): continue
        d1 = (a[1] - a[0]) / np.linalg.norm(a[1] - a[0]); d2 = (b[1] - b[0]) / np.linalg.norm(b[1] - b[0])
        if abs(d1 @ d2) > 0.7: continue
        joints.append((p, d1, d2, a[2], b[2], a[3] or b[3]))
crossings, signals = [], []
for p, d1, d2, w1, w2, big in [j for j in joints if j[5] or rng.random() < 0.45]:
    wc = wp(p)
    for d, w_self, w_other in ((d1, w1, w2), (d2, w2, w1)):
        for side in (-1, 1):
            crossings.append(r1(wc + d * side * (w_other * .5 + 3.0)) + [round(math.atan2(d[1], d[0]), 3), w_self])
    if big:
        for side in (-1, 1):
            q = wc + d1 * side * (w2 * .5 + 2.0) + d2 * side * (w1 * .5 + 2.0)
            signals.append(r1(q) + [round(math.atan2(d1[1] * side, d1[0] * side), 3)])

# ---- greenery
def scatter_in(polys, step, jitter, avoid):
    out = []
    m = raster(polys) & ~avoid
    for y in np.arange(200, 860, step):
        for x in np.arange(100, 1000, step):
            q = np.array([x, y]) + rng.uniform(-jitter, jitter, 2)
            if m[int(q[1] * K), int(q[0] * K)]: out.append(r1(wp(q)))
    return out
trees = scatter_in(PARKS, 3.6, 1.4, road_px | deck_px | raster(BASINS))
trees += scatter_in([LAND], 4.2, 1.5, ~(occ) | road_px)       # leftover corners become pocket gardens
av_trees, palms, lamps = [], [], []
def along(pts, off, step, start=0.0):
    out, done, nxt = [], 0.0, start + 8
    for p, q in zip(pts, pts[1:]):
        a, b = wp(p), wp(q); L = float(np.linalg.norm(b - a))
        if L < 0.1: continue
        d = (b - a) / L; n = np.array([-d[1], d[0]])
        while nxt < done + L:
            out.append((a + d * (nxt - done) + n * off, math.atan2(-n[1], -n[0])))
            nxt += step * float(rng.uniform(0.75, 1.35))
        done += L
    return out
_SA = np.array([wp(a) for a, b, w, _, n in segs]); _SB = np.array([wp(b) for a, b, w, _, n in segs])
_SW = np.array([w for a, b, w, _, n in segs]); _SN = np.array([n for a, b, w, _, n in segs])
_AB = _SB - _SA; _L2 = np.maximum((_AB ** 2).sum(1), 1e-6)
def on_road(q, own):     # is world point q on the carriageway of another street
    t = np.clip(((q - _SA) * _AB).sum(1) / _L2, 0, 1)
    d = np.linalg.norm(_SA + _AB * t[:, None] - q, axis=1)
    return bool(np.any((d < _SW * .5 + 2.0) & (_SN != own)))
for n, (w, pts, big) in enumerate(streets):
    for side in (-1, 1):
        for q, f in along(pts, side * (w * .5 + 1.6) , 34.0 if big else 48.0, 0 if side > 0 else 17):
            if not on_road(q, n): lamps.append(r1(q) + [round(f if side > 0 else f + math.pi, 3)])
        if big:
            for q, _ in along(pts, side * (w * .5 + 3.2), 17.0):
                if not on_road(q, n): av_trees.append(r1(q))
coast_in = [(128,300),(150,400),(163,450),(177,520),(191,578),(216,640),(233,656),(259,698),(286,740),(300,754),(420,756),(470,747),(540,742),(575,742)]
for p, q in zip(coast_in, coast_in[1:]):
    d = math.dist(p, q)
    for s in np.arange(1.0, d, 3.0):
        o = np.array(p) + (np.array(q) - np.array(p)) * s / d + np.array([2.6, -2.0])
        x, y = int(o[0] * K), int(o[1] * K)
        if land[y, x] and not road_px[y, x]: palms.append(r1(wp(o)))

parked = []
for n, (w, pts, big) in enumerate(streets):
    for side in (-1, 1):
        for q, f in along(pts, side * (w * .5 - 1.3), 7.0):
            if rng.random() < 0.09 and not on_road(q, n): parked.append(r1(q) + [round(f + math.pi / 2, 3)])

containers, ships, cranes = [], [], []
for yard in PORT_YARDS:
    m = raster([yard])
    for y in np.arange(660, 752, 2.3):
        for x in np.arange(255, 432, 5.0):
            if m[int(y * K), int(x * K)] and rng.random() < 0.8:
                containers.append(r1(wp((x, y))) + [int(rng.integers(1, 4)), int(rng.integers(4))])
ships = [r1(wp(p)) + [a, s] for p, a, s in (((205,240), 24, 95), ((286,806), 100, 70), ((520,790), 98, 60), ((720,752), 92, 70), ((168,580), 70, 55))]
cranes = [r1(wp(p)) + [a] for p, a in (((300,760), 90), ((418,757), 0), ((760,800), 180), ((830,806), 180), ((598,800), 90))]
boxes_on_piers = []
for poly in (PIERS[2], PIERS[0]):
    m = er(raster([poly]), 6)
    for y in np.arange(645, 815, 9.0):
        for x in np.arange(582, 876, 11.0):
            if m[int(y * K), int(x * K)]:
                boxes_on_piers.append(r1(wp((x, y))) + [round(float(rng.uniform(4, 9)) * S, 1), round(float(rng.uniform(4, 7)) * S, 1), int(rng.integers(5, 14)), ["shop", "flat", "shed"][int(rng.integers(3))], "wgd"[int(rng.integers(3))], (-11.0 if poly is PIERS[2] else 82.0) + float(rng.uniform(-5, 5)), "box", int(rng.integers(1000))])
buildings += boxes_on_piers

# ---- relief
ys_, xs_ = np.mgrid[0:1080, 0:1080]
lm_ = np.zeros((1080, 1080), np.uint8)
cv2.fillPoly(lm_, [np.array(LANDS[0], np.int32)], 255)
for q in BASINS: cv2.fillPoly(lm_, [np.array(q, np.int32)], 0)
edge = cv2.distanceTransform(lm_, cv2.DIST_L2, 5) * S                      # metres from the coast / airport
ramp = np.clip(edge / 320.0, 0, 1); ramp = ramp * ramp * (3 - 2 * ramp)
H = np.zeros((1080, 1080))
for cx, cy, top, sig in ((300, 430, 90, 74), (415, 645, 65, 60), (590, 585, 85, 68), (750, 612, 55, 46), (215, 345, 45, 46), (480, 440, 40, 46)):
    H += top * np.exp(-(((xs_ - cx) ** 2 + (ys_ - cy) ** 2) / (2.0 * sig * sig)))
bumps = cv2.GaussianBlur(np.random.default_rng(91).standard_normal((1080, 1080)), (0, 0), 40)
H += bumps / bumps.std() * 10.0                                            # dips and rises between the hills
flat = np.zeros((1080, 1080), np.uint8)                                    # the port quarter stays level
for q in PORT_YARDS + PIERS: cv2.fillPoly(flat, [np.array(q, np.int32)], 255)
keep_flat = np.clip(cv2.distanceTransform(255 - flat, cv2.DIST_L2, 5) * S / 260.0, 0, 1)
H = cv2.GaussianBlur(np.maximum(H, -8.0) * ramp * keep_flat, (0, 0), 3)
gy_, gx_ = np.gradient(H)
steep = float(np.percentile(np.hypot(gx_, gy_)[lm_ > 0], 99.5)) / S
if steep > 0.18: H *= 0.18 / steep                                          # driveable: about 15 % at most
def hill(p): return float(H[int(np.clip(p[1], 0, 1079)), int(np.clip(p[0], 0, 1079))])

# ---- decks in world space with their height profile
decks = []
for pts, w, ends, h in DECKS:
    P = [wp(p) for p in pts]
    dense = [P[0]]
    for a, b in zip(P, P[1:]):
        n = max(1, int(np.linalg.norm(b - a) / 14.0))
        dense += [a + (b - a) * (k + 1) / n for k in range(n)]
    dist = [0.0]
    for a, b in zip(dense, dense[1:]): dist.append(dist[-1] + float(np.linalg.norm(b - a)))
    out = []
    for p, s in zip(dense, dist):
        k = 1.0
        if ends[0]: k = min(k, s / 190.0)
        if ends[1]: k = min(k, (dist[-1] - s) / 190.0)
        out.append(r1(p) + [round(0.15 + (h - 0.15) * k, 2)])
    decks.append([w, out])

plan = {
    "y": GY, "s": S, "relief": True,
    "lands": [wl(p) for p in LANDS], "lots": yards_extra, "parks": [wl(p) for p in PARKS], "piers": [wl(p) for p in PIERS], "yards": [wl(p) for p in PORT_YARDS],
    "roads": [[s[0], wl(s[1]), s[2]] for s in streets], "taxi": [], "runways": [],
    "buildings": buildings, "decks": decks, "crossings": crossings, "signals": signals,
    "trees": trees, "av_trees": av_trees, "palms": palms, "lamps": lamps, "parked": parked,
    "containers": containers, "ships": ships, "cranes": cranes,
    "special": [[f, *r1(wp(p)), float(rng.choice([-24, -12, -4, 9, 18])), s, h * S] for f, p, s, h in SPECIAL],
    "spawn": r1(wp((486, 540))),
}
os.makedirs(os.path.join(R, "area2"), exist_ok=True)
# spawn: the closest point of an avenue to that spot
best = min((wp(a) + (wp(b) - wp(a)) * t for a, b, w, big, n in segs if big for t in np.linspace(.1, .9, 17)), key=lambda q: np.linalg.norm(q - wp((470, 560))))
plan["spawn"] = r1(best)
plan["spawn_y"] = round(GY + hill(world_to_px(*best)), 2)
pave = np.zeros((TH, TW), np.uint8)
for l in LANDS: cv2.fillPoly(pave, [np.round(np.array([tx(p) for p in l])).astype(np.int32)], 255)
for l in PARKS: cv2.fillPoly(pave, [np.round(np.array([tx(p) for p in l])).astype(np.int32)], 0)
Image.fromarray(pave).save(os.path.join(R, "area1", "pave.png.bin"), "PNG")
print("relief: %.0f m to %.0f m around quay level" % (H[lm_ > 0].min(), H.max()))
json.dump(plan, open(os.path.join(R, "area2", "plan.json"), "w"), separators=(",", ":"))

def texp(l): return np.array([tx(p) for p in l])
# ---- area 1: clear whatever stands under the new viaducts
p1 = os.path.join(R, "area1", "plan.json")
a1 = json.load(open(p1))
a1["highway"] = []
def clear(q, m):
    for pts, w, ends, h in DECKS:
        P = [wp(p) for p in pts]
        for a, b in zip(P, P[1:]):
            ab = b - a
            t = np.clip((q - a) @ ab / max(ab @ ab, 1e-6), 0, 1)
            if np.linalg.norm(a + ab * t - q) < w * .5 + m: return False
    return True
for key in ("buildings", "models"):
    a1[key] = [e for e in a1[key] if clear(np.array(e[:2]), 0.6 * max(e[2], e[3]) + 3)]
json.dump(a1, open(p1, "w"), separators=(",", ":"))

# ---- vegetation mask
mp = os.path.join(R, "area1", "mask.png.bin")
mask = np.array(Image.open(mp).convert("L"))
def fill(img, pts, val): cv2.fillPoly(img, [np.round(pts).astype(np.int32)], val)
fill(mask, texp(LAND), 255)
for pts, w, ends, h in DECKS:
    cv2.polylines(mask, [np.round(texp(pts)).astype(np.int32)], False, 255, int(w / PXM) + 3)
Image.fromarray(mask).save(mp, "PNG")

stamp = os.path.join(R, "area2", "terrain.stamp")
if not os.path.exists(stamp):
    path = os.path.join(R, "height_d16.bin")
    q = np.frombuffer(gzip.decompress(open(path, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64).cumsum(0).cumsum(1)
    a1poly = np.zeros((TH, TW), np.uint8)
    fill(a1poly, np.array([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in a1["poly"]]), 255)
    lm = np.zeros((TH, TW), np.uint8); fill(lm, texp(LAND), 255)
    reg = np.zeros((TH, TW), np.uint8); fill(reg, texp(REGION), 255)
    for pts, w, ends, h in DECKS[:4]:
        cv2.polylines(lm, [np.round(texp(pts)).astype(np.int32)], False, 255, 7)
    water = (reg > 0) & (lm == 0) & (a1poly == 0)
    for b in BASINS:
        bm = np.zeros((TH, TW), np.uint8); fill(bm, texp(b), 255); water |= bm > 0; lm[bm > 0] = 0
    soft = cv2.GaussianBlur(cv2.dilate(lm, np.ones((3, 3), np.uint8)).astype(np.float64) / 255.0, (0, 0), 5) * 2.0
    soft = np.clip(soft, 0, 1); soft[(q < 0) & (lm == 0)] = 0; soft[lm > 0] = 1
    q = np.rint(q * (1 - soft) + RAW_G * 10 * soft).astype(np.int64)
    q[water] = -60
    tz, tx_ = np.nonzero((lm > 0) & ~water & (a1poly == 0))
    full = np.linalg.solve(W[:, :2], np.stack([tx_, tz]).astype(float) - W[:, 2:])
    crop = np.linalg.solve(A[:, :2], full - A[:, 2:])
    cx = np.clip(crop[0], 0, 1079).astype(int); cy = np.clip(crop[1], 0, 1079).astype(int)
    q[tz, tx_] = np.rint((RAW_G + H[cy, cx] / MAP_SCALE) * 10).astype(np.int64)
    dd = np.diff(np.diff(q, axis=0, prepend=0), axis=1, prepend=0)
    assert np.abs(dd).max() < 32767
    open(path, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
    sp = os.path.join(R, "splat.png.bin")
    im = np.array(Image.open(sp).convert("RGB"))
    s2 = lambda l: texp(l) * [im.shape[1] / TW, im.shape[0] / TH]
    m = np.zeros(im.shape[:2], np.uint8); fill(m, s2(LAND), 255)
    im[m > 0] = (0, 0, 0)
    Image.fromarray(im).save(sp, "PNG")
    open(stamp, "w").write("area 2\n")
    print("terrain edited: land texels", int((lm > 0).sum()), "water", int(water.sum()))
print("streets", len(streets), "buildings", len(buildings), "crossings", len(crossings), "signals", len(signals),
      "trees", len(trees) + len(av_trees), "palms", len(palms), "lamps", len(lamps), "parked", len(parked), "containers", len(containers), "S", round(S, 2))
