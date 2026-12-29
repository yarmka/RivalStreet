#!/usr/bin/env python3
"""Terrain 25% smaller (MAP_SCALE 0.8 -> 0.6). The built districts keep their real size: they move as ONE block
together with their ground and harbour. Run ONCE on the 0.8 files (needs numpy, scipy, pillow)."""
import gzip, io, json, os
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

R = os.path.join(os.path.dirname(__file__), "..", "world", "maps", "rival")
OW, OH, NW, NH = 3072, 2880, 2304, 2160
P = 27200.0 / OW                       # metres per texel, same before and after
K = 0.75
OX, OZ = -13600 + P / 2, -12800 + P / 2
NX, NZ = -10200 + P / 2, -9600 + P / 2
KX, KZ = 590, 217                      # old texel = new texel + K (exact copy of the district ground)
DX = NX - OX - KX * P
DZ = NZ - OZ - KZ * P

raw = gzip.decompress(open(R + "/height_d16.bin", "rb").read())
assert len(raw) == OW * OH * 2, "already shrunk"
old = np.frombuffer(raw, "<i2").reshape(OH, OW).astype(np.int64).cumsum(1).cumsum(0) * 0.08

def is_pt(v):   # every district point has x in 2000..13000 and z in -10000..-500; no other pair looks like that
    return (len(v) >= 2 and all(isinstance(n, (int, float)) for n in v[:2])
            and 2000 < v[0] < 13000 and -10000 < v[1] < -500)

def move(v, pts):
    if isinstance(v, dict):
        return {k: move(x, pts) for k, x in v.items()}
    if isinstance(v, list):
        if is_pt(v):
            q = [round(v[0] + DX, 2), round(v[1] + DZ, 2)] + v[2:]
            pts.append(q[:2])
            return q
        return [move(x, pts) for x in v]
    return v

# ── plans ──
plans = {}
for a in ("area1", "area2", "area3", "area4"):
    plans[a] = move(json.load(open(f"{R}/{a}/plan.json", encoding="utf-8")), [])

# ── where the old ground is kept (new texel grid) ──
img = Image.new("L", (NW, NH), 0)
dr = ImageDraw.Draw(img)
def px(p): return ((p[0] - NX) / P, (p[1] - NZ) / P)
def walk(v):
    if isinstance(v, dict):
        for x in v.values(): walk(x)
    elif isinstance(v, list) and v:
        if is_pt_new(v):
            x, y = px(v); dr.ellipse([x - 4, y - 4, x + 4, y + 4], fill=255); return
        if all(isinstance(q, list) and is_pt_new(q) for q in v) and len(v) > 1:
            dr.line([px(q) for q in v], fill=255, width=8)
        for x in v: walk(x)
def is_pt_new(v):
    return len(v) >= 2 and all(isinstance(n, (int, float)) for n in v[:2]) and is_pt([v[0] - DX, v[1] - DZ])
for a, plan in plans.items():
    walk(plan)
    for key in ("lands", "paved", "yards"):
        for poly in plan.get(key, []): dr.polygon([px(q) for q in poly], fill=255)
    if plan.get("poly"): dr.polygon([px(q) for q in plan["poly"]], fill=255)
m = np.array(img) > 0
r = 45                                  # close the gaps between districts (~400 m)
pad = np.pad(m, r + 2)
pad = ndimage.distance_transform_edt(~pad) <= r
pad = ndimage.distance_transform_edt(pad) > r
m = m | pad[r + 2:-r - 2, r + 2:-r - 2]
dist = ndimage.distance_transform_edt(~m) * P
t = np.clip((dist - 200.0) / 700.0, 0, 1)
w = 1 - t * t * (3 - 2 * t)             # 1 = district ground, 0 = shrunk island

# ── heights ──
jj, ii = np.mgrid[0:NH, 0:NW]
x, z = NX + ii * P, NZ + jj * P
shrunk = ndimage.map_coordinates(old, [(z / K - OZ) / P, (x / K - OX) / P], order=1, mode="nearest") * K
kept = old[np.clip(jj + KZ, 0, OH - 1), np.clip(ii + KX, 0, OW - 1)]
new = w * kept + (1 - w) * shrunk
q = np.rint(new / 0.06).astype(np.int64)
d = np.diff(np.diff(q, axis=1, prepend=0), axis=0, prepend=0)
assert np.abs(d).max() < 32767
with open(R + "/height_d16.bin", "wb") as f:
    f.write(gzip.compress(d.astype("<i2").tobytes(), 9, mtime=0))

# ── splat (forest / farm / rock), same mapping ──
sp = np.array(Image.open(io.BytesIO(open(R + "/splat.png.bin", "rb").read())))
sh, sw = sp.shape[:2]                   # one splat pixel = 3 x 3 height texels
nsw, nsh = NW // 3, NH // 3
sj, si = np.mgrid[0:nsh, 0:nsw]
ci, cj = si * 3 + 1, sj * 3 + 1
sx, sz = NX + ci * P, NZ + cj * P
def at(wx, wz):
    u = ((wx - OX) / P - 1) / 3
    v = ((wz - OZ) / P - 1) / 3
    return np.stack([ndimage.map_coordinates(sp[..., c].astype(float), [v, u], order=1, mode="nearest") for c in range(3)], -1)
ws = w[cj, ci][..., None]
ns = ws * at(sx - DX, sz - DZ) + (1 - ws) * at(sx / K, sz / K)
Image.fromarray(np.rint(ns).astype(np.uint8), "RGB").save(R + "/splat.png.bin", "PNG", optimize=True)

for a, plan in plans.items():
    path = f"{R}/{a}/plan.json"
    text = open(path, encoding="utf-8").read()
    sep = (", ", ": ") if '": ' in text[:200] else (",", ":")
    open(path, "w", encoding="utf-8").write(json.dumps(plan, separators=sep, ensure_ascii=False))

np.save("/tmp/new_h.npy", new); np.save("/tmp/w.npy", w)
print("shift", DX, DZ)
