#!/usr/bin/env python3
"""Second pass over area 1 (run after area1_bake.py): extra layout traced on the same reference crop
(north-east service loops, west highway and interchange, residential unit, forest, fence) + vegetation mask.
Only adds keys to plan.json, so it is safe to run again."""
import json, math, os
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
g = {"__file__": os.path.join(HERE, "area1_bake.py")}
exec(open(g["__file__"]).read().split("POLY = [")[0], g)          # transforms only
R, wp, wl, tx, DU, uv = g["R"], g["wp"], g["wl"], g["tx"], g["DU"], None
path = os.path.join(R, "area1", "plan.json")
plan = json.load(open(path))

def smooth(pts, n=8):                       # Catmull-Rom through crop points
    p = [pts[0]] + pts + [pts[-1]]; out = []
    for i in range(1, len(p) - 2):
        for k in range(n):
            t = k / n
            out.append(tuple(0.5 * (2 * p[i][j] + (-p[i-1][j] + p[i+1][j]) * t + (2*p[i-1][j] - 5*p[i][j] + 4*p[i+1][j] - p[i+2][j]) * t*t
                       + (-p[i-1][j] + 3*p[i][j] - 3*p[i+1][j] + p[i+2][j]) * t**3) for j in (0, 1)))
    return out + [pts[-1]]

# north-east apron loops (the curved lanes of the reference)
curves = [
    [(612,305),(660,292),(712,300),(752,322),(790,345),(838,378),(850,420),(822,438),(790,420)],
    [(655,330),(668,306),(696,306),(712,326),(700,350),(668,352),(655,330)],
    [(712,300),(704,268),(670,252),(630,262),(612,305)],
    [(745,385),(775,360),(805,372),(806,405),(778,420),(745,385)],
    [(700,350),(740,420),(790,470),(835,490),(845,560),(832,610)],
]
# west highway, its twin along the south-west and the interchange loops
highway2 = [
    (30.0, [(60,-10),(72,80),(85,190),(98,300),(118,400),(135,500),(160,610),(215,685)]),
    (26.0, [(-10,500),(80,545),(150,600),(230,668),(330,725),(470,775),(600,825),(720,868),(850,930)]),
    (14.0, [(135,520),(190,570),(205,640),(170,665),(135,645),(135,600),(165,625)]),
    (14.0, [(118,400),(95,470),(105,540),(170,590),(250,690)]),
    (14.0, [(-10,530),(60,515),(135,520)]),
]
# residential unit: flat ground just north-west of the airport (crop px centre, size along / across the runway)
HOME_C, HOME_U, HOME_V = (150, 362), 62, 46
a = math.radians(DU); U = (math.cos(a), math.sin(a)); V = (-U[1], U[0])
def home(u, v): return (HOME_C[0] + U[0]*u + V[0]*v, HOME_C[1] + U[1]*u + V[1]*v)
home_poly = [home(u, v) for u, v in ((-31,-23),(31,-23),(31,23),(-31,23))]
link = [home(31, 0), (205, 392), (222, 420), (240, 455)]

plan["curves"] = [wl(smooth(c)) for c in curves]
plan["highway2"] = [[w, wl(smooth(l))] for w, l in highway2]
S = g["S"]
plan["home"] = {"c": wp(HOME_C), "du": round(DU, 2), "u": round(HOME_U*S, 1), "v": round(HOME_V*S, 1), "link": wl(smooth(link))}
plan["forest"] = wl([(105,95),(300,70),(430,160),(620,110),(700,150),(860,390),(860,440),(770,310),(425,200),(150,420),(150,300)])
plan["extra_planes"] = [[wp((782,520)), round(DU + 40, 1)], [wp((806,556)), round(DU - 50, 1)], [wp((588,510)), round(DU - 90, 1)]]
json.dump(plan, open(path, "w"), separators=(",", ":"))

# vegetation mask: nothing grows through the new roads and houses
TW, TH = g["TW"], g["TH"]
mp = os.path.join(R, "area1", "mask.png.bin")
m = Image.open(mp).convert("L"); d = ImageDraw.Draw(m)
t = lambda l: [tuple(tx(p)) for p in l]
d.polygon(t(home_poly), fill=255)
for w, l in highway2: d.line(t(smooth(l)), fill=255, width=6)
for c in curves: d.line(t(smooth(c)), fill=255, width=3)
d.line(t(smooth(link)), fill=255, width=3)
m.save(mp, "PNG")
print("ok", plan["home"]["c"])
