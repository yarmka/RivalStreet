#!/usr/bin/env python3
"""Area 1 (airport): everything is traced in pixels of the reference crop (PDF page 3, right side, 1080x1080).
Writes world/maps/rival/area1/plan.json + mask.png.bin, flattens height_d16.bin and paints splat.png.bin.
Run once on the original files:  python3 tools/area1_bake.py   (re-running only rewrites plan.json / mask)"""
import gzip, json, math, os
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

R = os.path.join(os.path.dirname(__file__), "..", "world", "maps", "rival")
TW, TH = 3072, 2880
MAP_SCALE = 0.8
PXM = 34000.0 * MAP_SCALE / TW
X0, Z0 = -17000 * MAP_SCALE + PXM / 2, -16000 * MAP_SCALE + PXM / 2
A = np.array([[0.2810255, 0.0000652, 729.5656], [-0.0000652, 0.2810255, 157.5747]])   # crop px -> full map px
W = np.array([[2.7433715, 0.0017263, -3.9293983], [0.0011944, 2.7152836, 1.7991016]])  # full map px -> height texel
GY = 18.0 * MAP_SCALE                      # ground level of the district (m)
S = 8.53 * MAP_SCALE                       # metres per crop pixel

def tx(p):
    f = A @ [p[0], p[1], 1]
    return W @ [f[0], f[1], 1]
def wp(p):
    t = tx(p)
    return [round(float(X0 + t[0] * PXM), 1), round(float(Z0 + t[1] * PXM), 1)]
def wl(l): return [wp(p) for p in l]

DU = math.degrees(math.atan2(780 - 298, 895 - 470))      # main runway direction (~48 deg)
DV = DU - 90                                             # across it

POLY = [(425,200),(850,447),(955,788),(848,880),(146,570),(127,447)]
# ---- ground: paved zones (concrete)
PAVED = [
    [(133,458),(285,322),(385,298),(428,325),(235,500),(182,562),(150,550)],                      # north-west apron + hangar row
    [(335,470),(478,378),(560,452),(465,548),(405,578),(350,520)],                                 # block A
    [(245,602),(300,540),(385,515),(470,540),(555,540),(600,520),(700,615),(785,700),(808,762),(772,795),(690,815),(640,802),(505,742),(350,662)],
    [(840,470),(878,478),(902,600),(890,645),(840,645)],                                           # east strip
    [(440,282),(490,268),(565,345),(602,356),(580,374),(532,372),(470,325)],                       # north runway apron
    [(553,470),(578,458),(603,478),(614,512),(590,524),(558,506)],                                 # middle apron
]
GRASS_HOLES = [   # lawns inside the paved zones
    [(408,552),(432,538),(452,552),(430,578)], [(525,672),(545,662),(552,680),(535,694)], [(495,575),(510,562),(528,578),(512,592)],
    [(530,600),(545,590),(560,608),(545,618)], [(487,555),(500,545),(512,560),(498,575)], [(420,715),(432,706),(448,724),(436,734)],
]
# ---- one clean grid: u runs along the main runway, v across it (+v = south-west). Nothing runs on top of anything else.
_O = np.array([464.0, 291.0]); _U = np.array([433.0, 486.0]) / math.hypot(433, 486); _V = np.array([-_U[1], _U[0]])
def uv(u, v): q = _O + _U * u + _V * v; return (float(q[0]), float(q[1]))
def seg(*pts): return [uv(*p) for p in pts]
def vmax(u): return 423 - 0.45 * (u + 5) - 16          # the boundary street along the south-west edge
def umax(v): return min(640, (423 - 16 - v) / 0.45 - 5)
RUNWAYS = [[uv(0, 0), uv(651, 0), 13], [uv(35, 62), uv(35, 362), 13]]
TAXI = [(5, seg((0, 28), (640, 28))), (5, seg((0, -30), (640, -30)))]
TAXI += [(4, seg((u, -30), (u, 28))) for u in (0, 160, 330, 500, 640)]
TAXI += [(4, seg((62, 28), (62, 362)))] + [(4, seg((35, v), (62, v))) for v in (70, 210, 355)]
TAXI += [(3, seg((0, -30), (100, -78), (374, -148), (520, -100), (640, -30))), (3, seg((200, -30), (200, -100))), (3, seg((450, -30), (450, -121)))]
ROADS = [(2.6, seg((85, 52), (umax(52), 52))), (2.6, seg((85, vmax(85)), (300, vmax(300) - 3), (470, vmax(470) + 2), (640, vmax(640))))]
ROADS += [(2.4, [(843, 470), (846, 520), (840, 575), (845, 645)])]
# ---- highway: two carriageways side by side
_HW = [(70,340),(112,430),(135,520),(165,625),(245,690),(420,750),(540,795),(650,838),(760,888),(860,930)]
def _side(l, o):
    out = []
    for i, q in enumerate(l):
        d = np.subtract(l[min(i + 1, len(l) - 1)], l[max(i - 1, 0)]); d = d / np.linalg.norm(d)
        out.append((q[0] - d[1] * o, q[1] + d[0] * o))
    return out
HIGHWAY = [(5, _side(_HW, -5)), (5, _side(_HW, 5))]
# ---- forest paths north of the airport (dirt)
PATHS = [
    [(130,135),(175,160),(230,150),(262,185),(300,190)], [(262,185),(250,250),(232,265),(228,330),(215,352)],
    [(148,240),(190,265),(232,265)], [(140,330),(185,318),(228,330),(268,328)], [(262,185),(300,235),(318,285),(345,305),(362,325)],
    [(230,150),(218,110),(250,95),(310,120),(380,150),(425,172)], [(380,150),(395,110),(450,95),(540,105),(600,135),(660,150)],
    [(660,150),(700,190),(745,230),(760,265),(742,285),(755,310)], [(600,135),(605,185),(650,215),(700,190)],
    [(760,265),(800,300),(835,350),(850,385),(848,430)], [(775,345),(790,390),(778,412),(800,440)],
]
# ---- buildings: cx, cy, along runway, across, height, kind, roof ; kinds: term office hall ring shed  ; roof: w g d
def b(cx, cy, lu, lv, h, k, roof="g", rot=None): return (cx, cy, lu, lv, h, k, roof, DU if rot is None else rot)
BUILDINGS = [
    # north-west
    b(282,345,28,20,18,"office","w"), b(372,333,40,32,22,"hall","d"), b(325,367,38,16,12,"office","w"), b(298,400,30,30,20,"ring","w"),
    b(251,419,30,22,16,"office","g"), b(312,431,28,18,14,"hall","g"), b(182,481,34,22,22,"office","w"), b(243,480,14,14,26,"office","w"),
    b(166,522,7,36,9,"shed","w"), b(188,508,7,36,9,"shed","g"), b(209,492,7,36,9,"shed","g"), b(265,462,20,14,12,"office","g"),
    b(396,362,7,44,12,"term","w"), b(350,398,20,28,14,"hall","g"), b(160,452,18,18,10,"office","g"),
    # block A between the two runways
    b(490,435,26,28,24,"ring","d"), b(465,464,28,28,20,"hall","g"), b(428,492,26,26,18,"hall","g"), b(494,489,20,24,22,"office","d"),
    b(450,523,28,20,16,"office","g"), b(524,458,20,22,14,"term","w"), b(447,452,6,100,14,"term","w"), b(385,508,24,16,12,"shed","w"),
    b(402,545,18,18,15,"office","g"),
    # south (terminal and support area)
    b(320,575,22,22,20,"ring","g"), b(352,548,22,22,16,"office","w"), b(373,590,20,20,18,"office","g"), b(287,600,20,26,14,"office","w"),
    b(398,592,26,28,22,"hall","g"), b(352,642,30,20,16,"hall","w"), b(440,690,18,16,15,"office","w"), b(424,678,12,12,12,"office","g"),
    b(468,705,14,14,18,"office","g"), b(503,718,8,28,12,"office","w"), b(515,650,26,22,18,"office","g"), b(530,614,24,24,20,"ring","g"),
    b(578,608,22,18,26,"ring","w"), b(546,640,28,24,18,"hall","g"), b(617,560,20,20,28,"office","g"), b(642,590,20,20,16,"office","g"),
    b(597,566,9,9,34,"office","w"), b(618,626,24,24,20,"ring","g"), b(655,640,24,22,18,"office","g"), b(574,685,30,22,22,"hall","g"),
    b(724,655,28,20,16,"office","g"), b(737,689,28,16,24,"office","w"), b(724,735,30,28,14,"hall","g"), b(737,773,38,24,12,"shed","g"),
    b(668,773,30,20,18,"office","g"), b(625,760,26,22,16,"office","g"), b(585,722,22,20,20,"office","w"), b(378,625,20,18,14,"office","g"),
    b(420,642,22,18,18,"hall","g"), b(300,545,18,16,12,"shed","g"),
    # east strip (square to the map)
    b(866,498,22,16,14,"hall","w",90), b(866,522,22,16,12,"office","g",90), b(869,547,22,16,14,"hall","w",90), b(872,573,22,16,12,"office","g",90),
    b(869,600,22,18,16,"hall","w",90), b(869,627,22,18,16,"hall","w",90),
    # small control buildings by the north apron
    b(537,300,12,12,10,"office","w"), b(552,293,10,8,8,"office","w"),
]
# ---- existing airport.glb pieces: piece, crop position, yaw of its long side (deg, crop axes), scale
KIT = [
    ["terminal",uv(408,91),DU,1.15], ["tower",uv(95,-52),0,1.6], ["tower",uv(312,91),0,1.0], ["hangars",uv(-70,245),DU,1.3],
    ["hangars",uv(-12,150),DU,1.0], ["firestation",uv(125,-55),DU,1.3], ["tanks",uv(505,91),DU,1.2], ["tanks",uv(-68,335),DU,1.0],
]
# ---- parked aircraft on their own stands north-east of the taxiway
PLANES = [(uv(u,-52), DV) for u in (235, 262, 289, 316, 343, 370, 397)] + [(uv(570,-55), DU+180)]
CAR_LOTS = [(uv(217,91),70,55), (uv(408,172),70,52), (uv(122,258),52,48), (uv(-68,60),30,30)]

# ---- infill: the reference blocks are packed. Fill the free paved ground with small buildings on the runway grid.
def clear_of_lines(bs):
    m = Image.new("L", (1080, 1080), 0); d = ImageDraw.Draw(m)
    for a_, b_, w in RUNWAYS: d.line([a_, b_], fill=255, width=int(w + 12))
    for w, l in TAXI + ROADS + HIGHWAY: d.line(l, fill=255, width=int(w + 4), joint="curve")
    arr = np.asarray(m); ok = []
    for bd in bs:
        cx, cy, lu, lv, rot = bd[0], bd[1], bd[2], bd[3], math.radians(bd[7])
        u = np.array([math.cos(rot), math.sin(rot)]); v = np.array([-u[1], u[0]])
        pts = [np.array([cx, cy]) + u * i * lu / 2 + v * j * lv / 2 for i in np.linspace(-1, 1, 9) for j in np.linspace(-1, 1, 9)]
        if not any(arr[int(q[1]), int(q[0])] for q in pts): ok.append(bd)
    return ok
BUILDINGS = clear_of_lines(BUILDINGS)

def infill():
    import sys
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import organic
    from shapely.geometry import Polygon, LineString
    from shapely.ops import unary_union
    rng = np.random.default_rng(7)
    def rect(cx, cy, lu, lv, ang):
        a = math.radians(ang); u = (math.cos(a), math.sin(a)); v = (-u[1], u[0])
        return Polygon([(cx + u[0] * i * lu / 2 + v[0] * j * lv / 2, cy + u[1] * i * lu / 2 + v[1] * j * lv / 2) for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
    taken = [rect(cx, cy, lu + 2, lv + 2, rot) for cx, cy, lu, lv, h, kd, rf, rot in BUILDINGS]
    for n, (px, py), a, sc in KIT:
        lu, lv = {"terminal": (46, 20), "tower": (6, 6), "hangars": (8, 16), "tanks": (6, 13), "firestation": (8, 6)}[n]
        taken.append(rect(px, py, lu * sc, lv * sc, a))
    taken += [rect(px, py, w + 2, d + 2, DU) for (px, py), w, d in CAR_LOTS]
    taken += [LineString(t).buffer(w / 2 + 2) for w, t in TAXI] + [LineString([a, b_]).buffer(w / 2 + 6) for a, b_, w in RUNWAYS]
    taken = unary_union(taken)
    zones = [([uv(88, 55), uv(636, 55), uv(636, vmax(636) - 3), uv(470, vmax(470)), uv(300, vmax(300) - 5), uv(88, vmax(88) - 3)],
              [uv(140, 110), uv(160, 260), uv(280, 120), uv(330, 230), uv(440, 110), uv(520, 90), uv(590, 75)], [DU - 9, DU + 18, DU, DU - 21, DU + 7, DU - 4, DU + 25]),
             ([uv(-92, 25), uv(14, 25), uv(14, 360), uv(-92, 350)], [uv(-40, 80), uv(-40, 200), uv(-40, 310)], [DU + 12, DU - 14, DU + 4]),
             (PAVED[3], [(862, 560)], [88])]
    fixed = [(l, w) for w, l in ROADS]
    roads, out, models, yards = [], [], [], []
    for poly, seeds, angles in zones:
        zone = Polygon(poly).buffer(0)
        area = zone.difference(taken)
        streets, lots = organic.generate(rng, zone, area, area, seeds, angles, block=(30, 66), lot=(7.0, 15.0), amp=1.8, fixed=fixed)
        roads += [(2.6 if big else 2.0, [tuple(q) for q in pts]) for big, pts in streets]
        for c, lu, lv, th, empty in lots:
            r, deg = rng.random(), round(math.degrees(th), 1)
            if empty:
                yards.append(wp(c) + [round(lu * S, 1), round(lv * S, 1), deg, ["parking", "parking", "garden", "court", "site"][int(rng.integers(5))]])
            elif r < 0.22:
                models.append(wp(c) + [round(lu * S, 1), round(lv * S, 1), deg, int(rng.integers(1000))])
            else:
                kind = ["office", "office", "hall", "shed", "term", "flat", "brick"][int(rng.integers(7))]
                shape = ["box", "box", "box", "L", "U", "step"][int(rng.integers(6))]
                h = int(rng.integers(8, 26)) if kind not in ("shed", "hall") else int(rng.integers(7, 14))
                out.append(wp(c) + [round(lu * S, 1), round(lv * S, 1), h, kind, "wggd"[int(rng.integers(4))], deg, shape, int(rng.integers(1000))])
    return out, models, roads, yards

plan = {
    "y": GY, "s": S, "du": DU,
    "poly": wl(POLY), "paved": [wl(p) for p in PAVED], "lawns": [wl(p) for p in GRASS_HOLES],
    "runways": [[wp(a), wp(b_), round(w * S, 1)] for a, b_, w in RUNWAYS],
    "taxi": [[round(w * S * 0.8, 1), wl(l)] for w, l in TAXI],
    "roads": [[round(w * S * 0.7, 1), wl(l)] for w, l in ROADS],
    "highway": [[round(w * S * 0.65, 1), wl(l)] for w, l in HIGHWAY],
    "paths": [wl(l) for l in PATHS],
    "buildings": [wp((cx, cy)) + [round(lu * S, 1), round(lv * S, 1), h, k, roof, round(rot, 1)] for cx, cy, lu, lv, h, k, roof, rot in BUILDINGS],
    "kit": [[n, wp(p), round(a, 1), s] for n, p, a, s in KIT],
    "planes": [[wp(p), round(a, 1)] for p, a in PLANES],
    "cars": [[wp(p), round(w * S, 1), round(d * S, 1)] for p, w, d in CAR_LOTS],
    "spawn": wp(uv(300, 130)),
}
for bd in plan["buildings"]:           # the reference's landmark blocks get their own shapes too
    k = int(abs(bd[0] * 7 + bd[1] * 3))
    bd += ["court" if bd[5] == "ring" else ["box", "L", "box", "U", "step"][k % 5], k % 1000]
    if bd[5] == "ring": bd[5] = "office"
extra, models, new_roads, yards = infill()
plan["buildings"] += extra
plan["models"] = models
plan["lots"] = yards
plan["roads"] += [[round(w * S * 0.7, 1), wl(l)] for w, l in new_roads]
print("infill", len(extra), "models", len(models))
os.makedirs(os.path.join(R, "area1"), exist_ok=True)
json.dump(plan, open(os.path.join(R, "area1", "plan.json"), "w"), separators=(",", ":"))

def texpoly(l): return [tuple(tx(p)) for p in l]
px_per_texel_line = lambda w: max(1, int(round(w * S / PXM)))

# ---- vegetation mask (no grass / trees / rocks), 1 texel of the mask = 1 height texel
mask = Image.new("L", (TW, TH), 0)
d = ImageDraw.Draw(mask)
P = texpoly(POLY)
d.polygon(P, fill=255); d.line(P + [P[0]], fill=255, width=8)
for w, l in HIGHWAY + ROADS + TAXI: d.line(texpoly(l), fill=255, width=px_per_texel_line(w) + 2)
for l in PATHS: d.line(texpoly(l), fill=255, width=2)
mask.save(os.path.join(R, "area1", "mask.png.bin"), "PNG")

stamp = os.path.join(R, "area1", "terrain.stamp")
if not os.path.exists(stamp):
    path = os.path.join(R, "height_d16.bin")
    d2 = np.frombuffer(gzip.decompress(open(path, "rb").read()), "<i2").reshape(TH, TW).astype(np.int64)
    q = d2.cumsum(0).cumsum(1)
    core = Image.new("L", (TW, TH), 0)
    c = ImageDraw.Draw(core)
    c.polygon(P, fill=255); c.line(P + [P[0]], fill=255, width=14)
    for w, l in HIGHWAY: c.line(texpoly(l), fill=255, width=10)
    k = np.asarray(core) > 0
    soft = np.asarray(core.filter(ImageFilter.GaussianBlur(18)), np.float64) / 255.0
    soft = np.clip(soft * 2.0, 0, 1)
    soft[(q < 0) & ~k] = 0          # outside the district the sea stays sea
    soft[k] = 1
    q2 = np.rint(q * (1 - soft) + GY / MAP_SCALE * 10 * soft).astype(np.int64)
    dd = np.diff(np.diff(q2, axis=0, prepend=0), axis=1, prepend=0)
    assert np.abs(dd).max() < 32767
    open(path, "wb").write(gzip.compress(dd.astype("<i2").tobytes(), 9))
    # splat: clear the district, forest north of the runways
    sp = os.path.join(R, "splat.png.bin")
    im = np.array(Image.open(sp).convert("RGB"))
    sw, sh = im.shape[1], im.shape[0]
    def small(l): return [(p[0] * sw / TW, p[1] * sh / TH) for p in texpoly(l)]
    forest = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(forest).polygon(small([(105,95),(300,70),(430,160),(620,110),(700,150),(850,390),(850,440),(425,196),(140,440),(150,300)]), fill=255)
    fm = (np.asarray(forest) > 0) & (im[..., 0] + im[..., 1] + im[..., 2] >= 0)
    im[fm] = (255, 0, 0)
    dm = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(dm).polygon(small(POLY), fill=255)
    im[np.asarray(dm) > 0] = (0, 0, 0)
    Image.fromarray(im).save(sp, "PNG")
    open(stamp, "w").write("area 1 flattened to %.1f m\n" % GY)
    print("terrain flattened:", int(k.sum()), "texels")
print("buildings", len(BUILDINGS), "spawn", plan["spawn"])
