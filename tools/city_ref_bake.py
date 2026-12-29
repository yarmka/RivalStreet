#!/usr/bin/env python3
"""Area 2 (the city) rebuilt from the reference photos in tools/ref: streets and roofs are read from the pixels.
px below = overview pixels (1344x756); world = M @ [u, v, 1]. Run BEFORE area4_bake.py, on the original terrain."""
import gzip, json, math, os
import cv2
import numpy as np
from PIL import Image
from scipy.signal import find_peaks
from shapely.geometry import Polygon, LineString, Point
from shapely.ops import unary_union

T = os.path.dirname(os.path.abspath(__file__)); R = os.path.join(T, "..", "world", "maps", "rival")
M = np.array([[6.1916, -0.7768, 3168.26], [-0.0117, 6.2167, -6470.91]])
TW, TH = 3072, 2880; PXM = 34000.0 * .8 / TW; X0, Z0 = -13600 + PXM / 2, -12800 + PXM / 2
Y = 14.4; K = 3; MPP = 6.2; rng = np.random.default_rng(52)
def w(p): return M @ [p[0], p[1], 1]
def r1(p): return [round(float(p[0]), 1), round(float(p[1]), 1)]
def wl(l): return [r1(w(p)) for p in l]
def yaw(a, b): d = w(b) - w(a); return math.atan2(d[1], d[0])

# ---------- composite of the three photos at 3x the overview ----------
comp = cv2.resize(cv2.imread(os.path.join(T, "ref", "overview.jpg")), None, fx=K, fy=K, interpolation=cv2.INTER_CUBIC)
for name, A in (("west", [[.6692, 0, .2026], [-.0002, .6648, -9.0693]]), ("east", [[.76, .0002, 687.519], [-.0001, .7582, -57.99]])):
    im = cv2.imread(os.path.join(T, "ref", name + ".jpg")); A = np.array(A) * K
    size = (comp.shape[1], comp.shape[0]); valid = np.zeros(im.shape[:2], np.uint8); valid[40:-4, 4:-4] = 255
    wp_ = cv2.warpAffine(im, A, size, flags=cv2.INTER_CUBIC); m = cv2.warpAffine(valid, A, size) > 250
    comp[m] = wp_[m]

# ---------- traced outlines ----------
LAND = [(103,182),(108,150),(128,138),(190,140),(345,104),(358,200),(450,241),(600,306),(740,383),(830,435),(900,478),(953,517),(927,537),(773,540),(763,577),(733,593),
        (673,597),(662,607),(660,622),(607,623),(557,622),(507,618),(443,625),(413,628),(267,627),(240,613),(210,560),(180,517),(163,483),(133,400),(117,367),(105,300)]
PARKS = [[(643,428),(693,430),(807,457),(920,517),(823,503),(740,495),(667,482)], [(667,515),(730,513),(775,542),(755,577),(697,580),(673,563)],
         [(413,417),(440,418),(443,462),(405,468)], [(497,578),(520,578),(520,610),(500,610)]]
def rect(x0,y0,x1,y1): return [(x0,y0),(x1,y0),(x1,y1),(x0,y1)]
PIERS = [rect(265,624,273,656), rect(303,624,310,689), [(328,624),(338,624),(343,676),(334,676)], rect(363,624,370,674), [(398,624),(406,624),(413,684),(404,684)],
         [(440,622),(448,622),(456,684),(448,684)], rect(558,616,612,689), rect(649,615,664,642), rect(645,640,675,689), [(729,596),(785,598),(866,618),(848,696),(727,694)]]
LINKS = [rect(770,575,780,600)]
AVENUES = [(24, [(346,104),(359,197),(452,238),(600,303),(740,380),(830,432),(920,479),(1000,505),(1062,522)]),
           (18, [(108,300),(120,370),(142,425),(167,480),(200,540),(240,606),(270,620),(330,626),(443,619),(505,613),(560,615),(610,617),(660,615)]),
           (16, [(150,190),(240,186),(343,173)]), (18, [(125,378),(200,374),(270,368)])]
DECKS = [(22, (True, False), 10.0, [(124,377),(200,372),(262,367),(340,356),(420,343),(470,340),(500,346),(545,363),(620,392),(700,418),(800,450),(880,475),(943,494)]),
         (15, (True, False), 11.5, [(470,258),(540,286),(600,314),(700,372),(800,428),(900,478),(943,494)]),
         (16, (True, False), 9.0, [(188,176),(240,205),(280,233),(370,293),(447,330),(540,362)])]
TOWERS = [rect(232,545,420,612)]          # long shadows in the photo: the high-rise waterfront
MID = [rect(235,235,330,330), rect(470,560,560,615)]
RIVER = [(607,313),(660,340),(720,362),(780,385),(840,420),(907,443),(960,470)]
LOW = [rect(103,140,175,240)]             # the round little-house quarter in the north-west
ISLAND = PIERS[-1]

def mask(polys, size=comp.shape[:2]):
    m = np.zeros(size, np.uint8)
    for p in polys: cv2.fillPoly(m, [(np.array(p, float) * K).astype(np.int32)], 255)
    return m
land = mask([LAND]); parks = mask(PARKS); town = land & ~parks
gray = cv2.cvtColor(comp, cv2.COLOR_BGR2GRAY)
hsv = cv2.cvtColor(comp, cv2.COLOR_BGR2HSV)

# ---------- streets: long dark ridges, any direction ----------
bh = cv2.morphologyEx(cv2.GaussianBlur(gray, (0, 0), .8), cv2.MORPH_BLACKHAT, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (13, 13))).astype(np.float32)
best = np.zeros_like(bh)
for deg in range(0, 180, 5):
    a = math.radians(deg); k = np.zeros((41, 41), np.float32)
    cv2.line(k, (int(20 - 20 * math.cos(a)), int(20 - 20 * math.sin(a))), (int(20 + 20 * math.cos(a)), int(20 + 20 * math.sin(a))), 1, 1)
    best = np.maximum(best, cv2.filter2D(bh, -1, k / k.sum()))
st = ((best > np.percentile(best[town > 0], 68)) & (town > 0) & (bh > 11)).astype(np.uint8) * 255
st = cv2.morphologyEx(st, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))
ZONES = [[(103,182),(130,138),(345,104),(358,200),(372,240),(372,335),(120,375),(105,300)],
    [(120,375),(372,335),(440,340),(420,420),(385,465),(170,505),(133,400)],
    [(170,505),(385,465),(520,462),(545,480),(550,625),(420,628),(267,627),(210,560)],
    [(358,200),(450,241),(600,306),(740,383),(830,435),(953,517),(920,517),(807,457),(693,430),(643,428),(540,362),(372,290)],
    [(372,290),(540,362),(643,428),(667,482),(667,515),(545,455),(450,465),(385,465),(420,420),(440,340),(372,335)],
    [(450,465),(545,455),(600,485),(610,575),(600,623),(550,625),(545,480),(520,462)],
    [(667,482),(740,495),(823,503),(920,517),(953,517),(927,537),(773,540),(730,513),(667,515)],
    [(600,485),(667,515),(673,563),(697,580),(755,577),(733,593),(673,597),(662,620),(600,623),(610,575)]]
H_, W_ = comp.shape[:2]
def grid_of(zm):
    ys, xs = np.nonzero(zm); v = bh[ys, xs]; cnt = []
    def profile(deg):
        a = math.radians(deg); off = xs * -math.sin(a) + ys * math.cos(a)        # offset across a street running at deg
        lo = off.min(); i = np.round(off - lo).astype(int)
        n_ = np.bincount(i); pr = np.bincount(i, v) / np.maximum(n_, 1)
        pr[n_ < 40] = 0
        base = cv2.blur(pr.astype(np.float32).reshape(-1, 1), (1, 41)).ravel()
        return pr - base, lo, n_
    score = {d: float((np.maximum(profile(d)[0], 0) ** 2).mean()) for d in np.arange(0, 180, .5)}
    t1 = max(score, key=score.get)
    t2 = max((d for d in score if 60 <= (d - t1) % 180 <= 120), key=score.get)
    if 25 < t1 % 90 < 50: t1, t2 = max((30.0, 120.5), key=score.get), min((30.0, 120.5), key=score.get)   # the leaning eastern grid
    return [(d, *profile(d)) for d in (t1, t2)]
thr = np.percentile(bh[town > 0], 66)
streets = []
for z in ZONES:
    zm = mask([z]) & town
    zgrow = cv2.dilate(zm, np.ones((15, 15), np.uint8)) & town
    for deg, pr, lo, n_ in grid_of(zm):
        a = math.radians(deg); u = np.array([math.cos(a), math.sin(a)]); nv = np.array([-u[1], u[0]])
        peaks, _ = find_peaks(pr, distance=24, prominence=4.0, height=3.0)
        for pk in peaks:
            off = pk + lo
            t = np.arange(-4200, 4200, 2.0)
            P_ = u * t[:, None] + nv * off
            inside = (P_[:, 0] > 4) & (P_[:, 0] < W_ - 5) & (P_[:, 1] > 4) & (P_[:, 1] < H_ - 5)
            t, P_ = t[inside], P_[inside]
            if not len(t): continue
            P_i = P_.astype(int); in_z = zgrow[P_i[:, 1], P_i[:, 0]] > 0
            val = np.max([bh[(P_i + np.round(nv * o).astype(int))[:, 1], (P_i + np.round(nv * o).astype(int))[:, 0]] for o in (-3, 0, 3)], axis=0)
            on = np.convolve((val > thr).astype(float), np.ones(21) / 21, mode="same") > .5
            on &= in_z
            idx = np.flatnonzero(on)
            if not len(idx): continue
            for run in np.split(idx, np.flatnonzero(np.diff(idx) > 14) + 1):
                p0, p1 = P_[run[0]] - u * 6, P_[run[-1]] + u * 6
                if np.linalg.norm(p1 - p0) > 55: streets.append([p0 / K, p1 / K])
    print("zone angles", [g[0] for g in grid_of(zm)])
DIAG = [[(383,412),(455,350)], [(387,447),(443,367)]]
final = []                                 # one street only where two zones both found it
for s_ in sorted(streets + [[np.array(a, float), np.array(b, float)] for a, b in DIAG], key=lambda L: -np.linalg.norm(L[1] - L[0])):
    mid = (s_[0] + s_[1]) / 2; d = (s_[1] - s_[0]) / np.linalg.norm(s_[1] - s_[0])
    for L in final:
        u = (L[1] - L[0]) / np.linalg.norm(L[1] - L[0]); nv = np.array([-u[1], u[0]]); t = (mid - L[0]) @ u
        if abs(d @ nv) < .2 and abs((mid - L[0]) @ nv) < 6 and -3 < t < np.linalg.norm(L[1] - L[0]) + 3: break
    else: final.append(s_)
streets = final
aven = [LineString(p) for _, p in AVENUES]
decks_px = [LineString(d[3]) for d in DECKS]

# ---------- buildings: bright / coloured roofs ----------
road_px = np.zeros(comp.shape[:2], np.uint8)
def draw(img, pts, wd, val=255): cv2.polylines(img, [(np.array(pts, float) * K).astype(np.int32)], False, val, max(1, int(round(wd / MPP * K))))
for s in streets: draw(road_px, s, 10)
for wd, p in AVENUES: draw(road_px, p, wd + 3)
for wd, _, _, p in DECKS: draw(road_px, p, wd + 6)
buildable = (town | mask(PIERS[6:7] + [ISLAND] + PIERS[8:9])) & ~road_px
buildable = cv2.erode(buildable, np.ones((2, 2), np.uint8))
loc = cv2.GaussianBlur(gray.astype(np.float32), (0, 0), 7)
roof = (((gray > loc + 12) & (gray > 112)) | ((hsv[..., 1] > 95) & (hsv[..., 2] > 110) & ((hsv[..., 0] < 22) | (hsv[..., 0] > 165)))).astype(np.uint8) * 255
roof &= buildable
roof = cv2.morphologyEx(roof, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
green = ((hsv[..., 0] > 32) & (hsv[..., 0] < 92) & (hsv[..., 1] > 60) & (town > 0)).astype(np.uint8) * 255
green = cv2.morphologyEx(green, cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
towers, mid, low = mask(TOWERS), mask(MID), mask(LOW)
def height_of(c, big):
    x, y = int(c[0]), int(c[1])
    if mask_at(ISLAND, c): return int(rng.integers(8, 11))
    if towers[y, x]: return int(rng.integers(45, 95)) if big > 22 else int(rng.integers(18, 34))
    if mid[y, x]: return int(rng.integers(24, 48)) if big > 30 else int(rng.integers(14, 26))
    if low[y, x]: return int(rng.integers(5, 9))
    return int(rng.integers(9, 22))
_pm = {}
def mask_at(poly, c):
    k = id(poly)
    if k not in _pm: _pm[k] = mask([poly])
    return _pm[k][int(c[1]), int(c[0])] > 0
buildings, taken = [], np.zeros(comp.shape[:2], np.uint8)
def add(c, a, b, ang, red=False):
    """c in composite px, a x b sides in composite px, ang in image radians."""
    u = np.array([math.cos(ang), math.sin(ang)]) / K
    d = M[:, :2] @ u
    lu, lv = a * MPP / K, b * MPP / K
    h = height_of(c, max(lu, lv))
    kind = "brick" if red else "tower" if h > 55 and rng.random() < .25 else "office" if h > 30 else "shed" if max(lu, lv) > 70 else ["flat", "shop", "office", "flat", "brick"][int(rng.integers(5))]
    if low[int(c[1]), int(c[0])]: kind = "house"
    shape = "house" if kind == "house" else "step" if h > 55 and rng.random() < .5 else "box"
    lum = gray[int(c[1]), int(c[0])]
    buildings.append(r1(w(c / K)) + [round(lu, 1), round(lv, 1), h, kind, "w" if lum > 175 else "g" if lum > 125 else "d",
                     round(math.degrees(math.atan2(d[1], d[0])), 1), shape, int(rng.integers(1000))])
n, lab, stats, cent = cv2.connectedComponentsWithStats(roof, connectivity=4)
for i in range(1, n):
    if stats[i, 4] < 22: continue
    x, y, bw, bh_, _ = stats[i]
    pts = np.column_stack(np.nonzero(lab[y:y + bh_, x:x + bw] == i))[:, ::-1] + [x, y]
    (cx, cy), (a, b), ang = cv2.minAreaRect(pts.astype(np.int32))
    if min(a, b) < 3.5 or stats[i, 4] / max(a * b, 1) < .42 or max(a, b) > 90: continue
    a, b = a + 1, b + 1
    add(np.array([cx, cy]), a, b, math.radians(ang), red=hsv[int(cy), int(cx), 1] > 95)
    cv2.fillPoly(taken, [cv2.boxPoints(((cx, cy), (a + 3, b + 3), ang)).astype(np.int32)], 255)
from_photo = len(buildings)
# darker roofs: fill what is left of every block, aligned with the nearest street
S = np.array([[s[0] * K, s[1] * K] for s in streets])
def near_angle(c):
    ab = S[:, 1] - S[:, 0]; t = np.clip(((c - S[:, 0]) * ab).sum(1) / (ab ** 2).sum(1), 0, 1)
    i = int(np.argmin(np.linalg.norm(S[:, 0] + ab * t[:, None] - c, axis=1)))
    return math.atan2(ab[i, 1], ab[i, 0])
free = buildable & ~taken & ~green
for y in range(int(100 * K), int(700 * K), 9):
    for x in range(int(100 * K), int(960 * K), 9):
        c = np.array([x, y], float)
        if not free[y, x]: continue
        ang = near_angle(c)
        for a, b in ((16, 13), (13, 9), (9, 8), (7, 6)):
            box = cv2.boxPoints(((x, y), (a, b), math.degrees(ang))).astype(np.int32)
            bx, by, bw, bh_ = cv2.boundingRect(box)
            m = np.zeros((bh_, bw), np.uint8); cv2.fillPoly(m, [box - [bx, by]], 255)
            if (free[by:by + bh_, bx:bx + bw][m > 0] > 0).all():
                add(c, a, b, ang)
                cv2.fillPoly(free, [cv2.boxPoints(((x, y), (a + 3, b + 3), math.degrees(ang))).astype(np.int32)], 0)
                break

# ---------- world plan ----------
roads = [[11.0, wl(s), 0] for s in streets if LineString(s).difference(unary_union([Polygon(p) for p in PARKS]).buffer(-2)).length > 12]
roads += [[float(wd), wl(p), 1] for wd, p in AVENUES]
decks = []
for wd, ends, h, p in DECKS:
    l = LineString([w(q) for q in p]); n_ = int(l.length / 14) + 1; out = []
    for s in np.linspace(0, l.length, n_):
        k = 1.0
        if ends[0]: k = min(k, s / 190)
        if ends[1]: k = min(k, (l.length - s) / 190)
        out.append(r1(l.interpolate(s).coords[0]) + [round(.15 + (h - .15) * k, 2)])
    decks.append([wd, out])
road_geo = unary_union([LineString(r[1]).buffer(r[0] / 2 + 1) for r in roads])
crossings, signals, seen = [], [], []
big = [LineString(r[1]) for r in roads if r[2]]
for a in big:
    for r in roads:
        if r[2]: continue
        x = a.intersection(LineString(r[1]))
        if x.geom_type != "Point" or any(math.dist(x.coords[0], q) < 45 for q in seen): continue
        seen.append(x.coords[0]); d = np.subtract(r[1][1], r[1][0]); d /= np.linalg.norm(d)
        for side in (-1, 1):
            q = np.array(x.coords[0]) + d * side * 14
            crossings.append(r1(q) + [round(math.atan2(d[1], d[0]), 3), 11.0])
        signals.append(r1(np.array(x.coords[0]) + d * 13 + np.array([-d[1], d[0]]) * 7) + [round(math.atan2(d[1], d[0]), 3)])
lamps, parked, av_trees = [], [], []
for wd, pts, main in roads:
    a, b = np.array(pts[0]), np.array(pts[-1])
    for p, q in zip(pts, pts[1:]):
        p, q = np.array(p), np.array(q); L = np.linalg.norm(q - p); d = (q - p) / L; nv = np.array([-d[1], d[0]]); f = math.atan2(nv[1], nv[0])
        for s in np.arange(12, L, 55 if main else 75):
            lamps.append(r1(p + d * s + nv * (wd / 2 + 1)) + [round(f + math.pi, 3)])
        for s in np.arange(8, L, 9):
            if rng.random() < .09: parked.append(r1(p + d * s + nv * (wd / 2 - 1.3)) + [round(math.atan2(d[1], d[0]) + math.pi / 2, 3)])
        if main:
            for s in np.arange(6, L, 16):
                c = p + d * s - nv * (wd / 2 + 3); av_trees.append(r1(c))
trees = []
for y in np.arange(410, 615, 2.0):
    for x in np.arange(400, 930, 2.0):
        q = np.array([x, y]) + rng.uniform(-.8, .8, 2); qx, qy = int(q[0] * K), int(q[1] * K)
        if parks[qy, qx] and hsv[qy, qx, 2] < 105: trees.append(r1(w(q)))      # dark canopy in the photo
for y in range(int(105 * K), int(625 * K), 6):
    for x in range(int(105 * K), int(950 * K), 6):
        if green[y, x] and rng.random() < .7: trees.append(r1(w((x / K, y / K))))
ships = [r1(w(p)) + [round(math.degrees(yaw(a, b))), s] for p, a, b, s in
         (((299,665),(306,630),(307,689),60), ((398,660),(399,625),(408,684),70), ((437,658),(440,625),(450,684),80), ((554,660),(558,625),(558,689),70), ((616,660),(612,625),(612,689),55))]
for d in ([(499,628),(522,666)],):
    a, b = np.array(d[0], float), np.array(d[1], float)
    for t in np.linspace(.15, .9, 6):
        for side in (-1, 1): ships.append(r1(w(a + (b - a) * t + side * np.array([3.0, -1.8]))) + [round(math.degrees(yaw((0, 0), (1, -.6)))), 16])
parks_w = [wl(p) for p in PARKS]
plan = {"y": Y, "s": MPP, "relief": True, "lands": [wl(LAND)], "lots": [], "parks": [], "piers": [wl(p) for p in PIERS + LINKS], "yards": [], "roads": roads,
        "taxi": [], "runways": [], "buildings": buildings, "decks": decks, "crossings": crossings, "signals": signals, "trees": trees, "av_trees": av_trees,
        "palms": wl([(x, y) for x, y in zip(np.linspace(118, 240, 30), np.interp(np.linspace(118, 240, 30), [118,133,163,180,210,240], [360,410,490,522,562,605]))]),
        "lamps": lamps, "parked": parked, "containers": [], "ships": ships, "cranes": [], "special": [], "green_parks": parks_w,
        "spawn": r1(w((413, 343))), "spawn_y": Y}
# never stand on the airport
a1 = json.load(open(os.path.join(R, "area1", "plan.json"))); air = Polygon(a1["poly"])
plan["buildings"] = [b for b in buildings if not air.buffer(max(b[2], b[3]) * .6).contains(Point(b[0], b[1]))]
for k in ("lamps", "parked", "trees", "av_trees"): plan[k] = [e for e in plan[k] if not air.contains(Point(e[0], e[1])) and not (k != "parked" and k != "lamps" and road_geo.intersects(Point(e[0], e[1])))]
# every footprint stays off the carriageway: shrink until it fits, else drop it
from shapely.prepared import prep
lanes = prep(unary_union([LineString(r[1]).buffer(r[0] / 2 + .6, cap_style=2) for r in plan["roads"]]))
def foot(b):
    a = math.radians(b[7]); u = np.array([math.cos(a), math.sin(a)]) * b[2] / 2; v = np.array([-math.sin(a), math.cos(a)]) * b[3] / 2; c = np.array(b[:2])
    return Polygon([c - u - v, c + u - v, c + u + v, c - u + v])
clean = []
for b in plan["buildings"]:
    for _ in range(5):
        if not lanes.intersects(foot(b)): clean.append(b); break
        b[2], b[3] = round(b[2] * .84, 1), round(b[3] * .84, 1)
        if min(b[2], b[3]) < 6: break
plan["buildings"] = clean
# ---------- details seen in the angled references ----------
boxes = prep(unary_union([foot(b) for b in plan["buildings"]]))
# landmark towers: the tall block in mid-town and the white high-rises behind the harbour
for u_, v_, h_, a_, b_ in ((262, 284, 82, 30, 22), (255, 565, 105, 26, 24), (292, 556, 78, 34, 22), (330, 572, 66, 28, 26), (368, 566, 88, 24, 24)):
    c = w((u_, v_)); tw = Polygon([c + (-a_ / 2, -b_ / 2), c + (a_ / 2, -b_ / 2), c + (a_ / 2, b_ / 2), c + (-a_ / 2, b_ / 2)])
    plan["buildings"] = [b for b in plan["buildings"] if not foot(b).intersects(tw.buffer(3))]
    plan["buildings"].append(r1(c) + [a_, b_, h_, "tower" if h_ > 100 else "office", "w", -8.0, "step", h_])
# trees in yards and along side streets (the references are leafy everywhere)
boxes = prep(unary_union([foot(b) for b in plan["buildings"]]))
extra = []
for wd, pts, main in plan["roads"]:
    p, q = np.array(pts[0]), np.array(pts[-1]); L = np.linalg.norm(q - p); d = (q - p) / L; nv = np.array([-d[1], d[0]])
    if rng.random() < .55:
        for s_ in np.arange(14, L - 8, 21):
            c = p + d * s_ + nv * (wd / 2 + 1.6)
            if not lanes.intersects(Point(c)): extra.append(r1(c))
rng.shuffle(extra); plan["av_trees"] += extra[:2600]
# cranes and stacked containers on the working piers, a few car parks by the harbour
plan["cranes"] = [r1(w(p)) + [a] for p, a in (((307, 668), 8), ((408, 662), 8), ((451, 664), 8))]
plan["containers"] = [r1(w((x, y))) + [int(rng.integers(1, 4))] for x in np.arange(563, 606, 7.0) for y in (630, 636)]
for u0, v0, u1, v1 in ((531, 586, 553, 610), (470, 592, 494, 612), (622, 590, 640, 612)):
    lot = Polygon([w((u0, v0)), w((u1, v0)), w((u1, v1)), w((u0, v1))])
    plan["buildings"] = [b for b in plan["buildings"] if not foot(b).intersects(lot)]
    plan.setdefault("patches", []).append([[0.16, 0.165, 0.175], 0.1, [r1(p) for p in lot.exterior.coords[:-1]]])
    x0, z0, x1, z1 = lot.bounds
    for x in np.arange(x0 + 4, x1 - 3, 6.5):
        for z in np.arange(z0 + 5, z1 - 4, 11.0):
            if lot.contains(Point(x, z)) and rng.random() < .7: plan["parked"].append([round(float(x), 1), round(float(z), 1), 0.0])
json.dump(plan, open(os.path.join(R, "area2", "plan.json"), "w"), separators=(",", ":"))

# ---------- terrain: the city is flat, the sea is where the photo has sea ----------
def tex(pts): return np.round([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in (w(p) for p in pts)]).astype(np.int32)
def tm(polys):
    m = np.zeros((TH, TW), np.uint8)
    for p in polys: cv2.fillPoly(m, [tex(p)], 255)
    return m > 0
air_m = np.zeros((TH, TW), np.uint8); cv2.fillPoly(air_m, [np.round([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in a1["poly"]]).astype(np.int32)], 255); air_m = air_m > 0
old = json.load(open(os.path.join(T, "..", "world", "maps", "rival", "area3", "plan.json")))
port = np.zeros((TH, TW), np.uint8)
for p in old["lands"]: cv2.fillPoly(port, [np.round([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in p]).astype(np.int32)], 255)
hp = os.path.join(R, "height_d16.bin")
q = np.frombuffer(gzip.decompress(open(hp, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64).cumsum(0).cumsum(1)
keep = air_m | (port > 0)
sea = tm([[(20,628),(267,629),(443,627),(507,620),(607,625),(660,624),(668,598),(734,596),(775,578),(790,540),(930,540),(1045,530),(1070,560),(940,720),(900,800),(-40,800),(-40,620)]])
flat = tm([[(100,135),(345,100),(358,198),(740,381),(1060,520),(953,545),(773,545),(733,597),(662,628),(443,629),(267,630),(238,615),(176,518),(100,300)]])
q[sea & ~keep] = -60
q[flat & ~keep] = 180
river = np.zeros((TH, TW), np.uint8); cv2.polylines(river, [tex(RIVER)], False, 255, int(45 / PXM))
q[(river > 0) & ~keep] = -25
q[tm(PIERS)] = np.minimum(q[tm(PIERS)], -40)
dd = np.diff(np.diff(q, axis=0, prepend=0), axis=1, prepend=0); assert np.abs(dd).max() < 32767
open(hp, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
pave = np.zeros((TH, TW), np.uint8); pave[tm([LAND]) & ~tm(PARKS)] = 255
Image.fromarray(pave).save(os.path.join(R, "area1", "pave.png.bin"), "PNG")
sp = os.path.join(R, "splat.png.bin"); im = np.array(Image.open(sp).convert("RGB"))
m = cv2.resize(flat.astype(np.uint8), (im.shape[1], im.shape[0]), interpolation=cv2.INTER_NEAREST) > 0; im[m] = 0; Image.fromarray(im).save(sp, "PNG")
mp = os.path.join(R, "area1", "mask.png.bin"); mk = np.array(Image.open(mp).convert("L")); mk[tm([LAND])] = 255; Image.fromarray(mk).save(mp, "PNG")
# debug picture: what was read, over the photo
dbg = comp.copy()
for s in streets: cv2.line(dbg, tuple((s[0] * K).astype(int)), tuple((s[1] * K).astype(int)), (0, 0, 255), 2)
cv2.imwrite("/tmp/city_read.jpg", dbg[300:1900, 280:2900])
print("streets", len(streets), "buildings", len(plan["buildings"]), "from photo", from_photo, "trees", len(plan["trees"]), "lamps", len(lamps))
