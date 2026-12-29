"""Irregular city fabric: districts with their own direction, uneven blocks, curved streets, mixed lots.
All in reference-crop pixels. Used by the area bake tools."""
import math
import numpy as np
from shapely.geometry import Polygon, LineString, MultiPoint, Point, box
from shapely.ops import unary_union, voronoi_diagram
from shapely.prepared import prep

class Warp:
    """A smooth, gentle bend applied to the whole district plan so streets curve together."""
    def __init__(self, rng, amp):
        self.amp = amp
        self.p = rng.uniform(0, 6.28, 6)
        self.l = rng.uniform(38, 95, 6)
    def __call__(self, q):
        x, y = q
        dx = math.sin(y / self.l[0] + self.p[0]) + 0.5 * math.sin((x + y) / self.l[1] * 1.7 + self.p[1])
        dy = math.sin(x / self.l[2] + self.p[2]) + 0.5 * math.sin((x - y) / self.l[3] * 1.7 + self.p[3])
        return np.array([x + dx * self.amp, y + dy * self.amp])
    def angle(self, q, ang):
        d = np.array([math.cos(ang), math.sin(ang)]) * 2.0
        v = self(q + d) - self(q - d)
        return math.atan2(v[1], v[0])

def lines_of(g):
    if g.is_empty: return []
    if g.geom_type == "LineString": return [g]
    return [p for x in getattr(g, "geoms", []) for p in lines_of(x)]

def polys_of(g):
    if g.is_empty: return []
    if g.geom_type == "Polygon": return [g]
    return [p for x in getattr(g, "geoms", []) for p in polys_of(x)]

def bsp(rng, x0, y0, x1, y1, lo, hi, cuts, leaves):
    w, h = x1 - x0, y1 - y0
    limit = rng.uniform(lo, hi)
    if max(w, h) <= limit or max(w, h) < lo * 1.4:
        leaves.append((x0, y0, x1, y1)); return
    t = rng.uniform(0.36, 0.64)
    if w * rng.uniform(.8, 1.25) >= h:
        m = x0 + w * t; cuts.append(((m, y0), (m, y1)))
        bsp(rng, x0, y0, m, y1, lo, hi, cuts, leaves); bsp(rng, m, y0, x1, y1, lo, hi, cuts, leaves)
    else:
        m = y0 + h * t; cuts.append(((x0, m), (x1, m)))
        bsp(rng, x0, y0, x1, m, lo, hi, cuts, leaves); bsp(rng, x0, m, x1, y1, lo, hi, cuts, leaves)

def near_parallel(a, b, others, dist, cos_lim=0.88):
    mid = Point((a + b) / 2)
    d = (b - a) / max(np.linalg.norm(b - a), 1e-9)
    for line in others:
        if line.distance(mid) > dist: continue
        s = line.project(mid)
        p, q = line.interpolate(max(s - 1, 0)), line.interpolate(min(s + 1, line.length))
        e = np.array([q.x - p.x, q.y - p.y]); e /= max(np.linalg.norm(e), 1e-9)
        if abs(d @ e) > cos_lim: return True
    return False

def generate(rng, land, road_area, lot_area, seeds=None, angles=None, block=None, lot=(6.5, 14), amp=0,
             street_w=1.9, fixed=(), empty=0.10, edge_roads=True):
    """A planned network in three levels: the reference's avenues, straight collectors that split the big
    pieces, and inside every piece its own square-cornered local grid. Each building fronts a street.
    Returns (streets [(is_big, points)], lots [(centre, width, depth, angle, is_empty)])."""
    lo, hi = lot
    depth = max(lo * 1.05, hi * 0.55)
    row = 2 * depth + street_w + 1.6                   # two lots back to back between two streets
    max_area = (depth * 13) ** 2
    fixed_lines = [LineString(p) for p, w in fixed]
    art = unary_union([LineString(p).buffer(w / 2 + 0.5) for p, w in fixed]) if fixed else Polygon()
    streets, done = [], list(fixed_lines)
    def dense(l):
        n = max(2, int(l.length / 8.0) + 1)
        return [np.array(l.interpolate(i / (n - 1), normalized=True).coords[0]) for i in range(n)]
    def emit(geom, big, min_len):
        for l in lines_of(geom):
            if l.length < min_len: continue
            a, b = np.array(l.coords[0]), np.array(l.coords[-1])
            if near_parallel(a, b, done, 7.0): continue
            streets.append((big, dense(l))); done.append(LineString([a, b]))
    def frame(poly):
        c = np.array(poly.minimum_rotated_rectangle.exterior.coords)[:4]
        e1, e2 = c[1] - c[0], c[2] - c[1]
        e = e1 if np.linalg.norm(e1) >= np.linalg.norm(e2) else e2
        U = e / np.linalg.norm(e)
        return U, np.array([-U[1], U[0]]), float(np.linalg.norm(e))
    regions = []
    def split(poly):
        if poly.area < max_area or len(regions) > 60:
            regions.append(poly); return
        U, V, length = frame(poly)
        o = np.array(poly.centroid.coords[0]) + U * length * rng.uniform(-.1, .1)
        cut = LineString([o - V * 2000, o + V * 2000])
        pieces = [q for q in polys_of(poly.difference(cut.buffer(street_w * 0.9))) if q.area > 30]
        if len(pieces) < 2:
            regions.append(poly); return
        emit(cut.intersection(poly.buffer(street_w + 1.2)).intersection(road_area), True, depth * 2)
        for q in pieces: split(q)
    for piece in polys_of(land.difference(art)):
        if piece.area > 40: split(piece)
    grids = []
    for reg in regions:
        U, V, _ = frame(reg)
        c0 = np.array(reg.centroid.coords[0])
        pts = np.array(reg.exterior.coords) - c0
        a, b = pts @ U, pts @ V
        back = lambda x, y, c0=c0, U=U, V=V: c0 + U * x + V * y
        ys = list(np.arange(b.min() + rng.uniform(.4, .9) * row, b.max() - depth * .5, row))
        xs, x = [], a.min() + rng.uniform(1.2, 2.6) * row
        while x < a.max() - row * .6:
            xs.append(x); x += rng.uniform(2.0, 3.4) * row
        reach = reg.buffer(street_w + 1.4).intersection(road_area)
        for y in ys:
            emit(LineString([back(a.min() - 5, y), back(a.max() + 5, y)]).intersection(reach), False, depth * 2.2)
        for x in xs:
            emit(LineString([back(x, b.min() - 5), back(x, b.max() + 5)]).intersection(reach), False, depth * 2.2)
        grids.append((reg, U, V, c0, ys, xs, a.min(), a.max()))
    road_union = unary_union([LineString(p).buffer(street_w * (0.95 if big else 0.7)) for big, p in streets] +
                             [LineString(p).buffer(w / 2 + 0.7) for p, w in fixed])
    blocked, area = prep(road_union), prep(lot_area)
    out, cells = [], {}
    def footprint(c, w, h, th):
        U = np.array([math.cos(th), math.sin(th)]); V = np.array([-U[1], U[0]])
        return Polygon([c + U * i * w / 2 + V * j * h / 2 for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
    def place(c, w, d, th):
        f = footprint(c, w, d, th)
        if not area.covers(f) or blocked.intersects(f): return False
        key = (int(c[0] // 40), int(c[1] // 40))
        if any(f.intersects(g) for i in (-1, 0, 1) for j in (-1, 0, 1) for g in cells.get((key[0] + i, key[1] + j), [])): return False
        cells.setdefault(key, []).append(f.buffer(0.3))
        out.append((c, w, d, th, rng.random() < empty))
        return True
    def terrace(p, t, n, length, gap_front, d_max):
        """Buildings side by side along one street front: p = start on the street axis, t along it, n away from it."""
        s = 0.4
        while s < length - lo * 0.7:
            w = float(rng.uniform(lo * 0.8, hi))
            w = min(w, length - s - 0.3)
            if w < lo * 0.7: break
            d = float(rng.uniform(.68, 1.0)) * d_max
            c = p + t * (s + w / 2) + n * (gap_front + d / 2)
            th = math.atan2(t[1], t[0])
            if place(c, w, d, th) or place(c - n * (d * .18), w * .72, d * .62, th):
                s += w + float(rng.uniform(.5, 1.3))
            else:
                s += lo * 0.6
    # fronts on the avenues and collectors first
    for big, pts in [(True, [np.array(q, float) for q in p]) for p, w in fixed] + [(b, p) for b, p in streets if b]:
        width = next((w for q, w in fixed if np.allclose(q[0], pts[0])), street_w)
        for p0, p1 in zip([pts[0]], [pts[-1]]) if len(pts) > 2 and len(fixed) == 0 else zip(pts, pts[1:]):
            L = float(np.linalg.norm(p1 - p0))
            if L < lo: continue
            t = (p1 - p0) / L; n = np.array([-t[1], t[0]])
            for side in (n, -n):
                terrace(p0, t, side, L, width / 2 + 0.9, depth)
    # then both fronts of every local street
    for reg, U, V, c0, ys, xs, amin, amax in grids:
        stops = [amin] + xs + [amax]
        for y in ys:
            for x0, x1 in zip(stops, stops[1:]):
                p = c0 + U * (x0 + street_w * .8) + V * y
                for side in (V, -V):
                    terrace(p, U, side, x1 - x0 - street_w * 1.6, street_w / 2 + 0.6, depth * 0.96)
    return streets, out
