#!/usr/bin/env python3
"""Area 4: everything around areas 1-3, traced on the reference overview (1344x756 px).
px -> world: X = 6.1916u - 0.7768v + 3168.3 ; Z = -0.0117u + 6.2167v - 6470.9  (~6.2 m per px).
Writes area4/plan.json, edits terrain + splat once (area4/terrain.stamp), updates mask and area1 plan.
Run after area1-3:  python3 tools/area4_bake.py"""
import gzip, json, math, os
import cv2
import numpy as np
from PIL import Image
from shapely.geometry import Polygon, LineString, Point, box
from shapely.ops import unary_union, triangulate
from shapely.prepared import prep

R = os.path.join(os.path.dirname(__file__), "..", "world", "maps", "rival")
OUT = os.path.join(R, "area4"); os.makedirs(OUT, exist_ok=True)
TW, TH = 3072, 2880
PXM = 34000.0 * 0.8 / TW
X0, Z0 = -13600 + PXM / 2, -12800 + PXM / 2
M = np.array([[6.1916, -0.7768, 3168.26], [-0.0117, 6.2167, -6470.91]])
Y = 14.4
rng = np.random.default_rng(44)

def w(p): q = M @ [p[0], p[1], 1]; return (float(q[0]), float(q[1]))
def wl(l): return [w(p) for p in l]
def r1(p): return [round(float(p[0]), 1), round(float(p[1]), 1)]
def tex(pts): return np.round(np.array([[(x - X0) / PXM, (z - Z0) / PXM] for x, z in pts])).astype(np.int32)
def smooth(pts, k=6):
    q = [np.array(p, float) for p in [pts[0]] + list(pts) + [pts[-1]]]
    out = []
    for i in range(1, len(q) - 2):
        p0, p1, p2, p3 = q[i - 1], q[i], q[i + 1], q[i + 2]
        for t in np.linspace(0, 1, k, endpoint=False):
            out.append(tuple(.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3)))
    return out + [tuple(q[-2])]
def road(l): return smooth(wl(l))

# ---------------- reference tracing (overview px) ----------------
WEST = [(-190,-45),(-120,-62),(-60,-88),(20,-72),(75,-95),(130,-64),(215,-70),(280,-46),(345,-30),(340,95),(330,120),(200,150),(150,160),(135,200),(140,300),(170,400),(205,480),(225,540),(232,585),(215,578),(195,515),(180,515),(160,502),(133,500),(124,487),(136,470),(138,450),(130,422),(115,397),(91,374),(66,360),(47,356),(42,374),(26,376),(20,357),(0,348),(-60,335),(-180,325)]
EAST = [(1125,-30),(1190,-62),(1260,-48),(1330,-75),(1420,-40),(1455,80),(1425,200),(1460,330),(1415,430),(1425,505),(1370,530),(1320,505),(1240,380),(1170,290),(1150,170)]
BEACH = [(47,356),(66,360),(91,374),(115,397),(130,422),(138,450),(136,470),(124,487),(116,486),(122,468),(125,449),(118,426),(104,404),(84,385),(62,371),(48,366)]
RIVER = [(13, [(945,-10),(974,28),(978,58),(1000,80),(1036,88),(1066,72),(1084,46),(1108,26),(1142,20)]),
         (4, [(1085,48),(1092,80),(1116,128),(1130,180),(1150,250),(1158,285)]), (3, [(1000,80),(1030,115),(1060,100),(1085,80)])]
# hills: u, v, height (m), sigma (px)
HILLS = [(160,40,135,42),(228,72,105,30),(75,10,110,38),(-70,70,190,70),(40,215,72,45),(5,290,55,35),(-90,220,120,60),
         (1262,25,140,48),(1345,120,120,45),(1215,-20,95,35),(1400,250,85,55),(1285,110,45,28)]
FOREST = [(105,45,24),(205,18,26),(215,95,26),(62,8,22),(150,95,14),(175,40,12),(10,200,30),(60,250,22),(-60,120,50),
          (1190,55,26),(1235,70,22),(1315,135,20),(1332,185,18),(1322,230,14),(1200,10,25)]
DRY = [(150,45,80),(250,70,30),(1280,60,85),(1340,210,45),(1075,20,35)]
# ground roads: width (m), main?, points
ROADS = [
    (14,1,[(-30,305),(10,330),(40,345),(68,348),(92,357),(108,372),(126,377),(142,376)]),
    (9,0,[(0,228),(22,213),(52,232),(74,263),(70,290),(46,301),(20,281),(-10,286)]),
    (9,0,[(0,178),(30,190),(55,206),(70,232),(82,262),(84,300),(70,326),(40,330),(10,305),(-10,262)]),
    (8,0,[(8,305),(40,316),(64,310),(80,291)]), (8,0,[(-5,135),(25,150),(40,185),(62,200),(82,210)]),
    (8,0,[(-5,160),(18,175),(20,215),(35,250),(62,255)]), (8,0,[(-5,245),(25,250),(45,270),(70,272)]),
    (9,0,[(0,48),(25,56),(45,84),(78,100),(122,112),(140,124),(150,130)]), (8,0,[(-5,30),(30,40),(52,62),(92,74),(132,96),(150,108)]),
    (12,0,[(264,-10),(273,34),(261,55),(275,78),(281,96),(262,108),(236,117),(214,128),(195,134)]),
    (8,0,[(272,0),(300,12),(340,16)]), (8,0,[(285,15),(292,45),(318,52),(340,45)]), (8,0,[(300,15),(303,55),(296,90)]),
    # east side
    (14,1,[(1155,-20),(1166,95),(1170,200),(1176,285),(1208,325),(1240,365),(1310,470),(1350,505)]),
    (8,0,[(1172,100),(1215,99),(1236,110)]), (8,0,[(1231,104),(1222,126),(1227,149),(1246,163),(1272,165),(1295,156),(1325,160)]),
    (8,0,[(1190,101),(1192,150),(1206,176),(1236,191),(1276,191),(1301,181),(1318,162)]),
    (8,0,[(1170,150),(1186,181),(1216,200),(1262,208),(1306,206),(1344,197)]), (9,0,[(1170,212),(1240,213),(1302,209),(1344,215)]),
    (8,0,[(1200,213),(1200,270),(1215,310),(1245,355),(1282,400),(1318,442),(1344,462)]),
    (8,0,[(1230,213),(1232,264),(1248,305),(1276,346),(1311,391),(1350,424)]),
    (8,0,[(1263,212),(1265,255),(1280,295),(1306,331),(1350,372)]), (8,0,[(1296,209),(1301,259),(1321,300),(1350,322)]),
    (8,0,[(1325,215),(1328,260),(1350,280)]), (8,0,[(1172,250),(1232,247),(1302,238),(1344,245)]), (8,0,[(1174,285),(1215,308),(1282,296),(1350,268)]),
    (8,0,[(1208,325),(1262,328),(1322,300)]), (8,0,[(1240,365),(1290,352),(1348,322)]), (8,0,[(1270,398),(1310,385),(1350,368)]), (8,0,[(1297,438),(1330,425),(1350,415)]),
]
# elevated: width, ramp(start,end), height, points
DECKS = [(13,(True,True),9.0,[(-60,35),(-10,70),(30,100),(60,135),(80,166),(91,200),(94,260),(97,300),(108,340),(124,378),(143,428),(163,470),(183,508),(200,545),(212,572)]),
         (13,(True,True),8.0,[(-60,42),(-12,77),(25,106),(54,139),(73,168),(84,201),(87,260),(90,301),(101,343),(117,381),(136,431),(156,473),(176,511),(193,548),(206,576)]),
         (18,(True,True),9.0,[(-40,70),(0,95),(33,128),(55,145),(80,139),(108,127),(135,124),(165,131),(196,139)]),
         (10,(True,True),6.0,[(98,200),(101,166),(114,144),(140,137),(182,140)]),
         (10,(True,True),5.0,[(75,160),(68,148),(55,149),(48,162),(54,175),(68,177),(80,168),(84,150),(100,128),(130,120),(200,135)])]
TRAILS = [[(100,28),(120,50),(150,34),(170,55),(200,65),(214,78),(250,82),(262,75)],[(150,-10),(166,25),(175,50),(172,56)],[(120,50),(125,75),(141,100),(180,120),(195,130)],
          [(150,34),(140,12),(100,4),(70,22),(40,28)],[(200,65),(196,95),(170,108),(141,100)],[(214,78),(232,45),(255,38),(266,20)]]
DIRT = [(6,[(1048,-15),(1064,34),(1104,60),(1150,90),(1166,130)]), (6,[(1172,183),(1150,200),(1132,218)]), (4,[(1062,30),(1095,8),(1150,6)])]
BREAK = [(197,602),(220,640),(252,700),(330,727),(412,728)]
WALL = [(935,715),(1052,578)]
DOCKS = [[(499,628),(522,666)],[(503,634),(492,638)],[(508,643),(496,648)],[(513,651),(502,656)],[(518,660),(508,664)],[(507,641),(519,637)],[(514,653),(527,649)],
         [(528,622),(528,610)],[(536,622),(536,610)],[(544,622),(544,610)]]
FIELDS = [("ball",315,78,24),("ball",397,163,40),("grass",371,122,26)]
SHEDS = [(1166,515,26,18),(1208,517,32,20),(1254,522,24,14),(1189,534,26,18),(1233,545,20,32),(1274,537,22,16),(1256,566,22,16),(1312,578,18,26),(1336,602,24,18),(1322,545,16,22)]

# ---------------- what already exists ----------------
plans = [json.load(open(os.path.join(R, "area%d" % i, "plan.json"))) for i in (1, 2, 3)]
a1, a2, a3 = plans
old_land = unary_union([Polygon(a1["poly"])] + [Polygon(p).buffer(0) for p in a2["lands"] + a3["lands"] + a2["green_parks"]])
old_b = unary_union([Point(b[0], b[1]).buffer(max(b[2], b[3]) * .6, 6) for p in plans for b in p["buildings"]])
old_roads = unary_union([LineString(r[1]).buffer(r[0] / 2 + 2) for p in plans for r in p["roads"]] +
                        [LineString([q[:2] for q in d[1]]).buffer(d[0] / 2 + 3) for p in plans for d in p.get("decks", [])])

def mask_of(polys=(), lines=()):
    m = np.zeros((TH, TW), np.uint8)
    for p in polys: cv2.fillPoly(m, [tex(p)], 255)
    for pts, wd in lines: cv2.polylines(m, [tex(pts)], False, 255, max(1, int(round(wd / PXM))))
    return m
protect = mask_of([list(g.exterior.coords) for g in getattr(old_land, "geoms", [old_land])])

# ---------------- terrain ----------------
hp = os.path.join(R, "height_d16.bin")
q = np.frombuffer(gzip.decompress(open(hp, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64).cumsum(0).cumsum(1)
stamp = os.path.join(OUT, "terrain.stamp")
if not os.path.exists(stamp):
    H = q.astype(np.float64) * 0.08                       # metres in game
    Minv = np.linalg.inv(np.vstack([M, [0, 0, 1]]))
    xs, zs = X0 + np.arange(TW) * PXM, Z0 + np.arange(TH) * PXM
    gx, gz = np.meshgrid(xs, zs)
    U = Minv[0, 0] * gx + Minv[0, 1] * gz + Minv[0, 2]
    V = Minv[1, 0] * gx + Minv[1, 1] * gz + Minv[1, 2]
    hill = np.zeros_like(H)
    for u, v, top, s in HILLS: hill += top * np.exp(-((U - u) ** 2 + (V - v) ** 2) / (2.0 * s * s))
    bumps = cv2.GaussianBlur(rng.standard_normal(H.shape), (0, 0), 7); hill *= 1 + 0.18 * bumps / bumps.std()
    west = mask_of([wl(WEST)])
    beach = mask_of([wl(BEACH)])
    flat = mask_of(lines=[(road(p), wd + 40) for wd, big, p in ROADS if big])   # main roads stay gentle
    keep = cv2.distanceTransform(255 - protect, cv2.DIST_L2, 5) * PXM           # metres from the old districts
    ramp = np.clip((keep - 40) / 320.0, 0, 1); ramp = ramp * ramp * (3 - 2 * ramp)
    soft = 1 - 0.65 * cv2.GaussianBlur(flat.astype(np.float64) / 255, (0, 0), 6)
    # west peninsula
    land_all = ((west > 0) | (protect > 0) | (H > 0)).astype(np.uint8)
    coast = cv2.distanceTransform(land_all, cv2.DIST_L2, 5) * PXM
    base = 2.0 + (Y - 2.0) * np.clip(coast / 90.0, 0, 1)
    tw = base + hill * ramp * soft * np.clip(coast / 260.0, 0, 1)
    sel = (west > 0) & (protect == 0)
    H[sel] = np.where(H[sel] > 20, np.maximum(H[sel], tw[sel]), tw[sel])
    H[(beach > 0) & (protect == 0)] = 1.3
    # east side: the suburb and its hills, filling the sea where the reference has land
    east = mask_of([wl(EAST)])
    coast_e = cv2.distanceTransform(((east > 0) | (protect > 0) | (H > 0)).astype(np.uint8), cv2.DIST_L2, 5) * PXM
    te = 2.0 + (Y - 2.0) * np.clip(coast_e / 90.0, 0, 1) + hill * ramp * soft * np.clip(coast_e / 260.0, 0, 1) * np.clip((U - 1165) / 45.0, 0, 1)
    sel = (east > 0) & (protect == 0)
    H[sel] = np.maximum(H[sel], te[sel])
    # wetland river
    for wd, pts in RIVER:
        m = mask_of(lines=[(road(pts), wd * 6.2)]) & ~protect
        d = cv2.distanceTransform(m, cv2.DIST_L2, 5) * PXM
        H[m > 0] = np.minimum(H[m > 0], 1.0 - np.minimum(d[m > 0] * 0.25, 4.0))
    # calm only the edited band
    ed = cv2.dilate(mask_of([wl(WEST), wl(EAST)]), np.ones((5, 5), np.uint8))
    bl = cv2.GaussianBlur(H, (0, 0), 1.2)
    sel = (ed > 0) & (protect == 0) & (beach == 0) & (bl > 2) & (H > 2)
    H[sel] = bl[sel]
    changed = np.abs(H - q * 0.08) > 0.05
    q = np.where(changed, np.rint(H / 0.08).astype(np.int64), q)
    dd = np.diff(np.diff(q, axis=0, prepend=0), axis=1, prepend=0)
    assert np.abs(dd).max() < 32767
    open(hp, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
    # splat: R forest, G dry soil
    sp = os.path.join(R, "splat.png.bin")
    im = np.array(Image.open(sp).convert("RGB")).astype(np.float64)
    sh, sw = im.shape[:2]
    noise = cv2.resize(cv2.GaussianBlur(rng.standard_normal((TH // 2, TW // 2)), (0, 0), 3), (TW, TH))
    noise /= noise.std()
    for blobs, ch in ((DRY, 1), (FOREST, 0)):
        m = np.zeros((TH, TW), bool)
        for u, v, r in blobs: m |= np.hypot(U - u, V - v) + noise * 7 < r
        m &= (protect == 0) & (H > 3)
        m = cv2.resize(m.astype(np.uint8), (sw, sh), interpolation=cv2.INTER_NEAREST) > 0
        im[m] = 0; im[..., ch][m] = 255
    Image.fromarray(im.astype(np.uint8)).save(sp, "PNG")
    open(stamp, "w").write("area 4\n")
    print("terrain texels changed", int(changed.sum()))
Hm = q * 0.08
def height(p):
    return float(Hm[int(np.clip(round((p[1] - Z0) / PXM), 0, TH - 1)), int(np.clip(round((p[0] - X0) / PXM), 0, TW - 1))])

# ---------------- roads, decks ----------------
roads, geo = [], []
for wd, big, pts in ROADS:
    line = LineString(road(pts))
    part = line.difference(old_land.buffer(-25))
    for l in getattr(part, "geoms", [part]):
        if l.length < 30: continue
        n = max(2, int(l.length / 25))
        pl = [l.interpolate(t).coords[0] for t in np.linspace(0, l.length, n)]
        run = []
        for p in pl + [None]:
            if p is not None and height(p) > 1.5: run.append(p)
            else:
                if len(run) > 1: roads.append([wd, [r1(a) for a in run], big]); geo.append((LineString(run), wd))
                run = []
road_geo = unary_union([l.buffer(wd / 2 + 1.5) for l, wd in geo])
decks, deck_lines = [], []
for wd, ends, h, pts in DECKS:
    l = LineString(road(pts)); n = int(l.length / 14) + 1
    out = []
    for s in np.linspace(0, l.length, n):
        k = 1.0
        if ends[0]: k = min(k, s / 150)
        if ends[1]: k = min(k, (l.length - s) / 150)
        out.append(r1(l.interpolate(s).coords[0]) + [round(0.3 + (h - 0.3) * k, 2)])
    decks.append([wd, out]); deck_lines.append(l.buffer(wd / 2 + 3))
deck_geo = unary_union(deck_lines)

# ---------------- coloured ground (cut into small cells so it follows the slopes) ----------------
patches = []
def patch(poly, col, lift=0.12, cell=14.0):
    poly = poly.buffer(0)
    x0, z0, x1, z1 = poly.bounds
    for x in np.arange(x0, x1, cell):
        for z in np.arange(z0, z1, cell):
            c = poly.intersection(box(x, z, x + cell, z + cell))
            for g in getattr(c, "geoms", [c]):
                if g.geom_type == "Polygon" and g.area > 2:
                    patches.append([col, lift, [r1(p) for p in g.exterior.coords[:-1]]])
patch(Polygon(wl(BEACH)), [0.72, 0.58, 0.37], 0.1, 20)
fields_geo = []
for kind, u, v, size in FIELDS:
    c = np.array(w((u, v))); h = size * 6.2 / 2
    sq = Polygon([tuple(c + np.array(d) * h) for d in ((-.9, -.7), (.7, -.9), (.9, .7), (-.7, .9))])
    fields_geo.append(sq)
    patch(sq, [0.10, 0.27, 0.06], 0.16)
    if kind == "ball":
        o = c + np.array([-h * .35, h * .35])
        fan = [tuple(o)] + [tuple(o + h * .75 * np.array([math.cos(a), math.sin(a)])) for a in np.linspace(-math.pi / 2, 0, 9)]
        patch(Polygon(fan), [0.45, 0.22, 0.09], 0.22)
fields_u = unary_union(fields_geo)
paths = []
for t in TRAILS: paths.append([3.5, [r1(p) for p in road(t)], [0.55, 0.42, 0.24]])
for wd, t in DIRT: paths.append([wd, [r1(p) for p in road(t)], [0.5, 0.4, 0.25]])
paths.append([6.0, [r1(w((678, 519))), r1(w((750, 570)))], [0.66, 0.56, 0.4]])
for park in a2["green_parks"][:2]:                       # winding walks and a pond in every large park
    pg = Polygon(park).buffer(0); c = pg.centroid
    for k, off in ((0, -22), (1, -70)):
        inner = pg.buffer(off)
        if inner.geom_type != "Polygon" or inner.area < 800: continue
        ring = list(inner.simplify(12).exterior.coords)[:-1]
        if len(ring) > 3: paths.append([3.0, [r1(p) for p in smooth(ring + ring[:1], 5)], [0.62, 0.52, 0.36]])
    for a in list(pg.exterior.coords)[:-1:2]:
        paths.append([2.5, [r1(a), r1((c.x + rng.uniform(-30, 30), c.y + rng.uniform(-30, 30)))], [0.62, 0.52, 0.36]])
    if pg.area > 30000:
        pond = Point(c.x + 35, c.y).buffer(min(38, math.sqrt(pg.area) * .1), 8)
        patch(pond.intersection(pg), [0.03, 0.12, 0.13], 0.3)

# ---------------- houses, sheds, trees ----------------
SUB = [wl(p) for p in [
    [(1172,88),(1216,85),(1250,95),(1262,110),(1236,128),(1244,148),(1272,142),(1300,150),(1350,165),(1350,505),(1312,470),(1240,365),(1180,290),(1170,200),(1186,192),(1172,150)],
    [(-30,15),(35,28),(58,58),(92,72),(140,98),(150,122),(110,128),(70,112),(40,82),(-30,55)],
    [(-30,105),(30,122),(60,168),(83,215),(86,300),(70,332),(40,338),(-30,310)],
    [(256,-10),(345,-10),(340,40),(326,100),(286,100),(274,45),(264,30)]]]
sub = unary_union([Polygon(p).buffer(0) for p in SUB])
ban = unary_union([road_geo, deck_geo, old_b, old_roads, fields_u, old_land.buffer(6)])
ban_p = prep(ban); sub_p = prep(sub)
buildings, parked, taken = [], [], {}
def free(c, r):
    k = (int(c[0] // 40), int(c[1] // 40))
    for i in range(-2, 3):
        for j in range(-2, 3):
            for o, s in taken.get((k[0] + i, k[1] + j), []):
                if math.dist(o, c) < r + s: return False
    return True
def claim(c, r): taken.setdefault((int(c[0] // 40), int(c[1] // 40)), []).append((tuple(c), r))
for l, wd in geo:
    if wd > 12.5: continue
    for row, chance in ((0, 0.92), (1, 0.55)):
        for side in (-1, 1):
            s = 9.0
            while s < l.length - 6:
                a = np.array(l.interpolate(s).coords[0]); b = np.array(l.interpolate(min(s + 4, l.length)).coords[0])
                d = (b - a) / max(np.linalg.norm(b - a), .01); n = np.array([-d[1], d[0]])
                lu, lv = rng.uniform(9, 15), rng.uniform(8, 11)
                c = a + n * side * (wd / 2 + 5 + lv / 2 + row * 16)
                s += lu + rng.uniform(3, 8)
                rad = math.hypot(lu, lv) * .46
                if rng.random() > chance or not sub_p.contains(Point(c)) or ban_p.intersects(Point(c).buffer(rad)) or not free(c, rad) or height(c) < 4: continue
                claim(c, rad)
                buildings.append(r1(c) + [round(float(lu), 1), round(float(lv), 1), int(rng.integers(5, 10)), "house", "wggdd"[int(rng.integers(5))],
                                          round(math.degrees(math.atan2(d[1], d[0])), 1), "house", int(rng.integers(1000))])
            if row == 0:
                for s in np.arange(15, l.length, 55):
                    a = np.array(l.interpolate(s).coords[0]); b = np.array(l.interpolate(min(s + 3, l.length)).coords[0])
                    d = b - a
                    if np.linalg.norm(d) > .5 and rng.random() < .2:
                        d /= np.linalg.norm(d); c = a + np.array([-d[1], d[0]]) * side * (wd / 2 - 1.2)
                        parked.append(r1(c) + [round(math.atan2(d[1], d[0]) + math.pi / 2, 3)])
for u, v, a, b in SHEDS:
    c = np.array(w((u, v)))
    if old_b.intersects(Point(c).buffer(30)) or old_roads.intersects(Point(c).buffer(35)) or height(c) < 3: continue
    claim(c, 70)
    buildings.append(r1(c) + [round(a * 4.3, 1), round(b * 4.3, 1), int(rng.integers(9, 16)), "shed", "wwg"[int(rng.integers(3))], 34.0, "box", int(rng.integers(1000))])
trees = []
x0, z0, x1, z1 = sub.bounds
for x in np.arange(x0, x1, 19.0):
    for z in np.arange(z0, z1, 19.0):
        c = (x + rng.uniform(-7, 7), z + rng.uniform(-7, 7))
        if rng.random() < 0.55 and sub_p.contains(Point(c)) and not ban_p.intersects(Point(c).buffer(3)) and free(c, 3) and height(c) > 4:
            trees.append(r1(c))
av_trees = []
for l, wd in geo:
    if wd >= 14:
        for s in np.arange(10, l.length, 18):
            p = l.interpolate(s)
            for off in (wd / 2 + 3.5,):
                c = (p.x + off * .7, p.y + off * .7)
                if height(c) > 3 and not road_geo.intersects(Point(c)) and not old_b.intersects(Point(c)): av_trees.append(r1(c))
palms = [r1(w((u + 5, v))) for a, b in zip(BEACH[:9], BEACH[1:9]) for u, v in np.linspace(a, b, 5)]
lamps = []
for l, wd in geo:
    for s in np.arange(20, l.length, 60 if wd > 10 else 90):
        a = np.array(l.interpolate(s).coords[0]); d = np.array(l.interpolate(min(s + 3, l.length)).coords[0]) - a
        if np.linalg.norm(d) > .5:
            d /= np.linalg.norm(d)
            lamps.append(r1(a + np.array([-d[1], d[0]]) * (wd / 2 + 1.6)) + [round(math.atan2(-d[0], d[1]), 3)])

# ---------------- breakwater, training wall, marina ----------------
def strip(pts, wd): return [r1(p) for p in LineString(wl(pts)).buffer(wd / 2, cap_style=2, join_style=2).exterior.coords[:-1]]
breakwaters = [[3.2, strip(BREAK, 16)], [1.6, strip(WALL, 9)]] + [[1.0, strip(d, 5)] for d in DOCKS]
ships = []
for d in DOCKS[1:7]:
    a, b = np.array(w(d[0])), np.array(w(d[1])); t = (b - a) / np.linalg.norm(b - a)
    for side in (-1, 1):
        c = (a + b) / 2 + np.array([-t[1], t[0]]) * side * 9
        ships.append(r1(c) + [round(math.degrees(math.atan2(t[1], t[0]))), 16])

plan = {"y": Y, "s": 6.2, "relief": True, "poly": [], "lands": [], "lots": [], "parks": [], "piers": [], "yards": [], "roads": roads,
        "taxi": [], "runways": [], "buildings": buildings, "decks": decks, "crossings": [], "signals": [], "trees": trees,
        "av_trees": av_trees, "palms": palms, "lamps": lamps, "parked": parked, "containers": [], "ships": ships, "cranes": [],
        "special": [], "spawn": r1(w((1240, 213))), "patches": patches, "walks": paths, "breakwaters": breakwaters}
# leafy blocks of the airport district
blocked = prep(unary_union([Point(b[0], b[1]).buffer(max(b[2], b[3]) * .62) for b in a1["buildings"]] +
                           [LineString(r[1]).buffer(r[0] / 2 + 3) for r in a1["roads"] + a1["taxi"]] +
                           [LineString(r[:2]).buffer(75) for r in a1["runways"]]))
spots = []
for b in a1["buildings"]:
    for _ in range(4):
        ang = rng.uniform(0, 2 * math.pi); d = max(b[2], b[3]) * .62 + rng.uniform(3, 10)
        c = (b[0] + math.cos(ang) * d, b[1] + math.sin(ang) * d)
        if not blocked.intersects(Point(c)): spots.append(r1(c))
rng.shuffle(spots); plan["trees"] += spots[:2800]
print("airport district trees", min(len(spots), 2800))
json.dump(plan, open(os.path.join(OUT, "plan.json"), "w"), separators=(",", ":"))

# ---------------- clear the sports fields, keep wild trees off roads and houses ----------------
for key in ("buildings", "models"):
    a1[key] = [e for e in a1[key] if not fields_u.intersects(Point(e[0], e[1]).buffer(max(e[2], e[3]) * .5))]
json.dump(a1, open(os.path.join(R, "area1", "plan.json"), "w"), separators=(",", ":"))
mp = os.path.join(R, "area1", "mask.png.bin")
mask = np.array(Image.open(mp).convert("L"))
for l, wd in geo: cv2.polylines(mask, [tex(l.coords)], False, 255, int(wd / PXM) + 3)
for p in SUB + [wl(BEACH)] + [list(f.exterior.coords) for f in fields_geo]: cv2.fillPoly(mask, [tex(p)], 255)
Image.fromarray(mask).save(mp, "PNG")
print("roads", len(roads), "houses", len(buildings), "trees", len(trees) + len(av_trees), "patches", len(patches), "paths", len(paths), "lamps", len(lamps))
